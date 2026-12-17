import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

const _controlPort = 990;
const _ioTimeout = Duration(seconds: 15);
const _listingTimeout = Duration(minutes: 1);
const _uploadTimeout = Duration(minutes: 30);
const _timelapseTimeout = Duration(minutes: 10);
const _maxListingBytes = 1024 * 1024;
const _maxEntries = 10000;
const _maxTimelapseBytes = 512 * 1024 * 1024;
const _timelapseDirectory = '/timelapse/';
final _invalidAccessCode = RegExp(r'[^\x21-\x7e]');
final _gcodeExtension = RegExp(r'\.gcode$', caseSensitive: false);
final _timelapseExtension = RegExp(r'\.(?:mp4|avi)$', caseSensitive: false);
final _timelapseSize = RegExp(r'^213 ([0-9]+)$');
final _timelapseTimestamp = RegExp(r'^213 ([0-9]{14}(?:\.[0-9]+)?)$');
final _unsafeUploadCharacters = RegExp(r'[^a-zA-Z0-9_-]+');
final _unsafeEntryCharacters = RegExp(
  r'[\x00-\x1f\x7f-\x9f/\\\u202a-\u202e\u2066-\u2069]',
);
final _passiveTuple = RegExp(r'\(([0-9]{1,3}(?:,[0-9]{1,3}){5})\)');
final _replyPrefix = RegExp(r'^([1-5][0-9]{2})([ -]|$)');
final _unixListing = RegExp(
  r'^([d-])[rwxstST-]{9}[+@.]?\s+\d+\s+\S+\s+\S+\s+(\d+)'
  r'\s+\S+\s+\d+\s+[\d:]+\s+(.+)$',
);

abstract interface class FtpConnection {
  Stream<List<int>> get input;
  Future<void> write(List<int> bytes);
  Future<void> close();
  void destroy();
}

/// A video selected from an authenticated printer directory listing.
final class FtpsTimelapse {
  const FtpsTimelapse._(this.name, this._metadata);

  final String name;
  final ({int size, String modified}) _metadata;
  int get size => _metadata.size;
  String get modified => _metadata.modified;
}

/// LAN file transfer over the printer's implicit FTPS service.
///
/// [connect] authenticates the configured printer for every connection, including
/// the passive data port, and returns a socket with TLS already established.
/// Firmware that requires TLS resumption needs a connector that can carry the
/// control session across to the data connection.
/// https://cdn1.bambulab.com/trust-center/file/bambulab-security-whitepaper-en.pdf
/// https://github.com/voska/bambu/blob/main/docs/protocol.md#ftps-upload-and-read-only-downloads
class BambuFtps {
  BambuFtps({required this._connect, required this._password});

  final Future<FtpConnection> Function(int port) _connect;
  final String _password;
  _FtpsSession? _session;

  Future<List<Map<String, dynamic>>> list() => _run((session) async {
    try {
      return await session.transfer(
        'MLSD /',
        (socket) => _readListing(socket, _machineEntry),
        timeout: _listingTimeout,
      );
    } on _RejectedReply catch (error) {
      if (error.operation != 'MLSD' ||
          !const {500, 501, 502, 504}.contains(error.code)) {
        rethrow;
      }
    }
    return session.transfer(
      'LIST /',
      (socket) => _readListing(socket, _unixEntry),
      timeout: _listingTimeout,
    );
  });

  Future<List<FtpsTimelapse>> listTimelapses() => _run(
    (session) => session.wait(() async {
      final names = await _listTimelapseNames(session);
      final entries = <FtpsTimelapse>[];
      for (final name in names) {
        entries.add(FtpsTimelapse._(name, await _timelapseInfo(session, name)));
      }
      return entries;
    }(), timeout: _listingTimeout),
  );

  /// Publishes an app-owned copy in a new directory after the printer confirms
  /// the transfer. The caller owns cleanup of the returned file's directory.
  Future<File> downloadTimelapse(
    FtpsTimelapse entry,
    Future<Directory> Function() temporaryDirectory,
  ) async {
    if (!_validTimelapseName(entry.name)) throw _timelapseNotListed;
    if (entry.size <= 0 || entry.size > _maxTimelapseBytes) {
      throw const _FtpsError(
        'The printer timelapse is empty or exceeds 512 MB.',
      );
    }
    return _run((session) async {
      // Only a completed authenticated directory listing can issue an entry.
      // Give RETR its own control connection and resumable TLS ticket.
      if (await _timelapseInfo(session, entry.name) != entry._metadata) {
        throw _changedTimelapse;
      }

      final directory = await (await session.wait(
        temporaryDirectory(),
      )).createTemp('timelapse-');
      final file = File('${directory.path}/${entry.name}');
      Future<void>? receiving;
      try {
        await session.transfer(
          'RETR $_timelapseDirectory${entry.name}',
          (socket) =>
              receiving = _receiveTimelapse(session, socket, file, entry.size),
          timeout: _timelapseTimeout,
        );
        if (await _timelapseInfo(session, entry.name) != entry._metadata) {
          throw _changedTimelapse;
        }
        return file;
      } catch (_) {
        session.close();
        // A cancelled wait can finish before an in-flight local write settles.
        // Wait for the file handle to close before deleting its directory.
        await receiving?.catchError((Object _) {});
        try {
          await directory.delete(recursive: true);
        } on FileSystemException {
          // The OS may already have reclaimed the temporary directory.
        }
        rethrow;
      }
    });
  }

  Future<String> upload(String path, String name) async {
    if (!_gcodeExtension.hasMatch(path)) throw _plainGcodeRequired;
    final remote = _uploadName(name);
    return _run((session) async {
      final file = File(path);
      if (await session.wait(FileSystemEntity.type(path)) !=
          FileSystemEntityType.file) {
        throw const _FtpsError('The prepared print file is unavailable.');
      }
      final length = await session.wait(file.length());
      if (length == 0) {
        throw const _FtpsError('The prepared print file is empty.');
      }

      // Validate before creating a printer file, then check every chunk again
      // while streaming in case the source changed after validation.
      await _readGcode(file, length, session);
      await session.transfer(
        'STOR /$remote',
        (socket) => _readGcode(file, length, session, socket: socket),
        timeout: _uploadTimeout,
      );
      return remote;
    });
  }

  void cancel() => _session?.close();

  Future<T> _run<T>(Future<T> Function(_FtpsSession) action) async {
    if (_password.isEmpty ||
        _password.length > 128 ||
        _invalidAccessCode.hasMatch(_password)) {
      throw const _FtpsError('The printer access code is invalid.');
    }
    if (_session != null) {
      throw const _FtpsError(
        'A printer file operation is already in progress.',
      );
    }

    final session = _FtpsSession(_connect);
    _session = session;
    try {
      await session.login(_password);
      return await action(session);
    } finally {
      session.close();
      _session = null;
    }
  }
}

class _FtpsSession {
  _FtpsSession(this._connect);

  final Future<FtpConnection> Function(int) _connect;
  final _sockets = <FtpConnection>{};
  final _cancelWaits = <void Function()>{};
  bool _closed = false;
  late final FtpConnection _control;
  _ReplyReader? _reader;

  // Control replies and transfer commands follow RFC 959. The printer starts
  // with TLS, then uses the data channel protection negotiated in RFC 4217.
  // https://www.rfc-editor.org/rfc/rfc959
  // https://www.rfc-editor.org/rfc/rfc4217#section-12.7
  Future<void> login(String password) async {
    _control = await _open(_controlPort);
    _reader = _ReplyReader(_control);
    final greeting = await _readReply();
    _expect(greeting.code == 120 ? await _readReply() : greeting, const {
      220,
    }, 'connection');
    final user = await _command('USER bblp', const {230, 331});
    if (user.code == 331) {
      await _command('PASS $password', const {230});
    }
    await _command('PBSZ 0', const {200});
    await _command('PROT P', const {200});
    await _command('TYPE I', const {200});
  }

  Future<T> transfer<T>(
    String command,
    Future<T> Function(FtpConnection) moveData, {
    required Duration timeout,
  }) async {
    final passive = await _command('PASV', const {227});
    final port = _passivePort(passive.line);
    final operation = command.split(' ').first;

    // Send the transfer command before starting the passive TLS handshake.
    // Some servers need the data TCP connection before issuing 150.
    await _send(command);
    final pending = _open(port);
    pending.ignore();
    try {
      _expect(await _readReply(), const {125, 150}, operation);
      final socket = await pending;
      final result = await wait(moveData(socket), timeout: timeout);
      await wait(socket.close());
      _expect(await _readReply(), const {226, 250}, operation);
      return result;
    } finally {
      pending.then(_release).ignore();
    }
  }

  Future<_Reply> _readReply() => wait(_reader!.read());

  Future<_Reply> _command(String command, Set<int> expected) async {
    await _send(command);
    final reply = await _readReply();
    _expect(reply, expected, command.split(' ').first);
    return reply;
  }

  Future<void> _send(String command) async {
    if (_closed) throw _cancelled;
    await wait(_control.write(utf8.encode('$command\r\n')));
  }

  Future<FtpConnection> _open(int port) async {
    var abandoned = false;
    FtpConnection? connected;
    final pending = Future.sync(() => _connect(port)).then((socket) {
      if (abandoned || _closed) {
        socket.destroy();
      } else {
        _sockets.add(socket);
        connected = socket;
      }
      return socket;
    });
    try {
      return await wait(pending);
    } catch (_) {
      abandoned = true;
      final socket = connected;
      if (socket != null) _release(socket);
      rethrow;
    }
  }

  Future<T> wait<T>(Future<T> future, {Duration timeout = _ioTimeout}) async {
    final cancelled = Completer<T>();
    void cancel() => cancelled.completeError(_cancelled);

    _cancelWaits.add(cancel);
    try {
      final result = Future.any([future, cancelled.future]);
      if (_closed) cancel();
      return await result.timeout(timeout);
    } finally {
      _cancelWaits.remove(cancel);
    }
  }

  void _release(FtpConnection socket) {
    if (_sockets.remove(socket)) socket.destroy();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    for (final cancel in _cancelWaits) {
      cancel();
    }
    for (final socket in _sockets) {
      socket.destroy();
    }
    _sockets.clear();
    _reader?.cancel();
  }
}

const _cancelled = _FtpsError('The printer file operation was cancelled.');
const _plainGcodeRequired = _FtpsError(
  'Choose a plain .gcode file for Bambu LAN.',
);
const _changedFile = _FtpsError(
  'The prepared print file changed during upload.',
);
const _timelapseNotListed = _FtpsError(
  'Refresh the printer timelapse list first.',
);
const _changedTimelapse = _FtpsError(
  'The printer timelapse changed. Refresh the list.',
);

bool _validTimelapseName(String name) =>
    name.length > 4 &&
    name.length <= 255 &&
    !name.startsWith('.') &&
    _timelapseExtension.hasMatch(name) &&
    !_unsafeEntryCharacters.hasMatch(name) &&
    utf8.encode(name).length <= 255;

Future<Set<String>> _listTimelapseNames(_FtpsSession session) async {
  final names = await session.transfer(
    'NLST $_timelapseDirectory',
    (socket) => _readListing(socket, (line) {
      final name = line.startsWith(_timelapseDirectory)
          ? line.substring(_timelapseDirectory.length)
          : line;
      return _validTimelapseName(name) ? name : null;
    }, strictUtf8: true),
    timeout: _listingTimeout,
  );
  return names.toSet();
}

Future<({int size, String modified})> _timelapseInfo(
  _FtpsSession session,
  String name,
) async {
  final path = '$_timelapseDirectory$name';
  final sizeReply = await session._command('SIZE $path', const {213});
  final modifiedReply = await session._command('MDTM $path', const {213});
  final size = int.tryParse(
    _timelapseSize.firstMatch(sizeReply.line)?.group(1) ?? '',
  );
  final modified = _timelapseTimestamp.firstMatch(modifiedReply.line)?.group(1);
  if (size == null || modified == null) {
    throw const _FtpsError('The printer returned invalid timelapse metadata.');
  }
  return (size: size, modified: modified);
}

Future<void> _receiveTimelapse(
  _FtpsSession session,
  FtpConnection socket,
  File file,
  int size,
) async {
  final output = await file.open(mode: FileMode.writeOnly);
  final chunks = StreamIterator(socket.input);
  var remaining = size;
  try {
    while (await session.wait(chunks.moveNext())) {
      final bytes = chunks.current;
      remaining -= bytes.length;
      if (remaining < 0) throw _changedTimelapse;
      await output.writeFrom(bytes);
    }
    if (remaining != 0) throw _changedTimelapse;
  } finally {
    try {
      await chunks.cancel();
    } finally {
      await output.close();
    }
  }
}

Future<void> _readGcode(
  File file,
  int length,
  _FtpsSession session, {
  FtpConnection? socket,
}) async {
  final chunks = StreamIterator(file.openRead());
  final decoder = const Utf8Decoder().startChunkedConversion(_DiscardText());
  var remaining = length;
  try {
    while (await session.wait(chunks.moveNext())) {
      final bytes = chunks.current;
      remaining -= bytes.length;
      if (remaining < 0) throw _changedFile;
      // Allow tabs and newlines in G-code while rejecting binary data,
      // including a 3MF archive renamed with a .gcode extension.
      for (final byte in bytes) {
        if (byte == 127 ||
            (byte < 32 && byte != 9 && byte != 10 && byte != 13)) {
          throw _plainGcodeRequired;
        }
      }
      decoder.add(bytes);
      if (socket != null) await session.wait(socket.write(bytes));
    }
    if (remaining != 0) throw _changedFile;
    decoder.close();
  } on FormatException {
    throw _plainGcodeRequired;
  } finally {
    await chunks.cancel();
  }
}

class _DiscardText extends StringConversionSink {
  @override
  void addSlice(String chunk, int start, int end, bool isLast) {}

  @override
  void close() {}
}

void _expect(_Reply reply, Set<int> expected, String operation) {
  if (!expected.contains(reply.code)) {
    throw _RejectedReply(reply.code, operation);
  }
}

int _passivePort(String reply) {
  final tuples = _passiveTuple.allMatches(reply);
  if (tuples.length != 1) {
    throw const _FtpsError('The printer returned an invalid FTP data port.');
  }
  final parts = tuples.single.group(1)!.split(',').map(int.parse).toList();
  if (parts.any((part) => part > 255)) {
    throw const _FtpsError('The printer returned an invalid FTP data port.');
  }
  final port = parts[4] * 256 + parts[5];
  if (port < 1024) {
    throw const _FtpsError('The printer returned an invalid FTP data port.');
  }
  // The tuple's address is discarded. The connector keeps the control host.
  return port;
}

String _uploadName(String name) {
  var stem = name.replaceFirst(_gcodeExtension, '').trim();
  stem = stem.replaceAll(_unsafeUploadCharacters, '-');
  stem = stem.replaceAll(RegExp(r'^[-_]+|[-_]+$'), '');
  if (stem.isEmpty) stem = 'print';
  if (stem.length > 48) stem = stem.substring(0, 48);

  final random = Random.secure();
  final suffix = List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  return '$stem-$suffix.gcode';
}

Future<List<T>> _readListing<T>(
  FtpConnection socket,
  T? Function(String line) parseEntry, {
  bool strictUtf8 = false,
}) async {
  final bytes = <int>[];
  await for (final chunk in socket.input.timeout(_ioTimeout)) {
    if (bytes.length + chunk.length > _maxListingBytes) {
      throw const _FtpsError('The printer file list exceeded the size limit.');
    }
    bytes.addAll(chunk);
  }

  final entries = <T>[];
  final listing = utf8.decode(bytes, allowMalformed: !strictUtf8);
  for (final line in const LineSplitter().convert(listing)) {
    final entry = parseEntry(line);
    if (entry == null) continue;
    if (entries.length == _maxEntries) {
      throw const _FtpsError('The printer file list exceeded the entry limit.');
    }
    entries.add(entry);
  }
  return entries;
}

// MLSD facts and the filename delimiter are defined in RFC 3659 section 7.
// https://www.rfc-editor.org/rfc/rfc3659#section-7
Map<String, dynamic>? _machineEntry(String line) {
  final separator = line.indexOf(' ');
  if (separator <= 0) return null;
  final facts = <String, String>{};
  for (final fact in line.substring(0, separator).split(';')) {
    final equals = fact.indexOf('=');
    if (equals > 0) {
      facts[fact.substring(0, equals).toLowerCase()] = fact.substring(
        equals + 1,
      );
    }
  }
  final type = facts['type']?.toLowerCase();
  if (type != 'file' && type != 'dir') return null;
  return _entry(line.substring(separator + 1), type == 'dir', facts['size']);
}

Map<String, dynamic>? _unixEntry(String line) {
  final parsed = _unixListing.firstMatch(line);
  if (parsed == null) return null;
  return _entry(parsed.group(3)!, parsed.group(1) == 'd', parsed.group(2));
}

Map<String, dynamic>? _entry(String name, bool directory, String? rawSize) {
  if (name.isEmpty ||
      name == '.' ||
      name == '..' ||
      _unsafeEntryCharacters.hasMatch(name)) {
    return null;
  }
  final size = int.tryParse(rawSize ?? '', radix: 10);
  return {
    'name': name,
    'directory': directory,
    'size': size != null && size >= 0 ? size : 0,
  };
}

class _Reply {
  const _Reply(this.code, this.line);

  final int code;
  final String line;
}

class _ReplyReader {
  _ReplyReader(FtpConnection socket) : _chunks = StreamIterator(socket.input);

  static const _maxLine = 8192;
  static const _maxReply = 65536;
  final StreamIterator<List<int>> _chunks;
  List<int> _chunk = const [];
  int _offset = 0;

  void cancel() => _chunks.cancel().ignore();

  Future<_Reply> read() async {
    final first = await _line();
    final prefix = _replyPrefix.firstMatch(first);
    if (prefix == null) {
      throw const _FtpsError('The printer returned an invalid FTP reply.');
    }
    final code = int.parse(prefix.group(1)!);
    if (prefix.group(2) != '-') return _Reply(code, first);

    final marker = '$code ';
    var total = first.length;
    while (total < _maxReply) {
      final line = await _line();
      total += line.length + 2;
      if (total <= _maxReply && line.startsWith(marker)) {
        return _Reply(code, line);
      }
    }
    throw const _FtpsError('The printer FTP reply exceeded the size limit.');
  }

  Future<String> _line() async {
    final bytes = <int>[];
    while (bytes.length <= _maxLine) {
      if (_offset == _chunk.length) {
        if (!await _chunks.moveNext()) {
          throw const _FtpsError('The printer closed the FTP connection.');
        }
        _chunk = _chunks.current;
        _offset = 0;
      }
      final byte = _chunk[_offset++];
      if (byte == 10 && bytes.isNotEmpty && bytes.last == 13) {
        bytes.removeLast();
        return latin1.decode(bytes);
      }
      bytes.add(byte);
    }
    throw const _FtpsError('The printer FTP reply exceeded the line limit.');
  }
}

class _FtpsError implements Exception {
  const _FtpsError(this.message);

  final String message;

  @override
  String toString() => message;
}

class _RejectedReply implements Exception {
  const _RejectedReply(this.code, this.operation);

  final int code;
  final String operation;

  @override
  String toString() => code == 522
      ? 'The printer rejected the secure FTP data connection (FTP 522).'
      : 'The printer rejected the FTP $operation (FTP $code).';
}
