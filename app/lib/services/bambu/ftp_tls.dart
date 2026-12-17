import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'ftps.dart';

const _connectTimeout = Duration(seconds: 12);
const _recordBufferSize = 16 * 1024;
final _invalidIdentity = RegExp(r'[^a-zA-Z0-9._-]');

/// A bidirectional TLS stream shared by printer protocols.
abstract class PrinterSocket extends StreamView<Uint8List> {
  PrinterSocket(super.stream);

  factory PrinterSocket.secure(SecureSocket socket) = _DartPrinterSocket;

  InternetAddress get remoteAddress;
  int get remotePort;
  Future<void> get done;
  void add(List<int> bytes);
  Future<void> flush();
  void destroy();
}

class _DartPrinterSocket extends PrinterSocket {
  _DartPrinterSocket(this._socket) : super(_socket);

  final SecureSocket _socket;

  @override
  InternetAddress get remoteAddress => _socket.remoteAddress;

  @override
  int get remotePort => _socket.remotePort;

  @override
  Future<void> get done => _socket.done;

  @override
  void add(List<int> bytes) => _socket.add(bytes);

  @override
  Future<void> flush() => _socket.flush();

  @override
  void destroy() => _socket.destroy();
}

/// The FTPS control and passive data streams share a private TLS session cache.
/// The configured numeric address is used for TCP and the printer serial is used
/// as the TLS certificate identity against the supplied CA certificates.
class FtpTlsSession {
  factory FtpTlsSession({
    required String host,
    required String serial,
    required Uint8List roots,
    required int port,
    DynamicLibrary? library,
  }) {
    final address = InternetAddress.tryParse(host);
    if (address == null ||
        serial.isEmpty ||
        serial.length > 64 ||
        _invalidIdentity.hasMatch(serial) ||
        roots.isEmpty ||
        roots.length > 1024 * 1024 ||
        port < 1 ||
        port > 65535) {
      throw const HandshakeException(
        'The printer TLS configuration is invalid.',
      );
    }
    final api = _FtpTlsApi(library ?? _platformLibrary());
    final pem = calloc<Uint8>(roots.length);
    try {
      pem.asTypedList(roots.length).setAll(0, roots);
      final context = api.contextNew(pem, roots.length);
      if (context == nullptr) {
        throw const HandshakeException(
          'The printer TLS trust configuration is invalid.',
        );
      }
      return FtpTlsSession._(api, context, address, serial, port);
    } finally {
      calloc.free(pem);
    }
  }

  FtpTlsSession._(
    this._api,
    this._context,
    this._address,
    this._serial,
    this._port,
  );

  final _FtpTlsApi _api;
  final Pointer<Void> _context;
  final InternetAddress _address;
  final String _serial;
  final int _port;
  final _pending = <ConnectionTask<Socket>>{};
  final _connections = <FtpTlsConnection>{};
  bool _disposed = false;

  Future<FtpTlsConnection> connect(
    int port, {
    Duration timeout = _connectTimeout,
  }) async {
    _checkOpen();
    if (port != _port && (port < 1024 || port > 65535)) {
      throw const SocketException('The printer FTP data port is invalid.');
    }
    final task = await Socket.startConnect(_address, port);
    if (_disposed) {
      task.socket.then((socket) => socket.destroy()).ignore();
      task.cancel();
      _checkOpen();
    }
    _pending.add(task);
    final Socket socket;
    try {
      socket = await task.socket.timeout(timeout);
    } catch (_) {
      task.socket.then((socket) => socket.destroy()).ignore();
      task.cancel();
      rethrow;
    } finally {
      _pending.remove(task);
    }
    if (_disposed) {
      socket.destroy();
      _checkOpen();
    }

    final identity = _serial.toNativeUtf8();
    final Pointer<Void> tls;
    try {
      tls = _api.tlsNew(_context, identity, port == _port ? 1 : 0);
    } finally {
      malloc.free(identity);
    }
    if (tls == nullptr) {
      socket.destroy();
      throw const HandshakeException('Unable to initialize printer TLS.');
    }

    final connection = FtpTlsConnection._(
      _api,
      tls,
      socket,
      _connections.remove,
      StreamController<Uint8List>(),
    );
    _connections.add(connection);
    try {
      await connection._start().timeout(timeout);
      _checkOpen();
      return connection;
    } catch (_) {
      connection.destroy();
      rethrow;
    }
  }

  void _checkOpen() {
    if (_disposed) {
      throw const SocketException('The printer TLS session is closed.');
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final task in _pending) {
      task.cancel();
    }
    for (final connection in _connections.toList()) {
      connection.destroy();
    }
    _api.contextFree(_context);
  }

  static DynamicLibrary _platformLibrary() => Platform.isAndroid
      ? DynamicLibrary.open('libplate_bambu.so')
      : DynamicLibrary.process();
}

class FtpTlsConnection extends PrinterSocket implements FtpConnection {
  FtpTlsConnection._(
    this._api,
    this._tls,
    this._socket,
    this._onDestroy,
    this._plaintext,
  ) : super(_plaintext.stream);

  final _FtpTlsApi _api;
  final Pointer<Void> _tls;
  final Socket _socket;
  final void Function(FtpTlsConnection) _onDestroy;
  final _buffer = calloc<Uint8>(_recordBufferSize);
  final _handshake = Completer<void>();
  final _done = Completer<void>();
  final _outbound = <Uint8List>[];
  final StreamController<Uint8List> _plaintext;
  late final StreamSubscription<Uint8List> _transport;
  bool _authenticated = false;
  bool _closed = false;
  bool _peerClosed = false;
  Future<void>? _closing;
  Future<void>? _flushing;
  int _bufferedBeforeListening = 0;
  bool _resumed = false;
  Object? _failure;

  bool get resumed => _resumed;

  @override
  InternetAddress get remoteAddress => _socket.remoteAddress;

  @override
  int get remotePort => _socket.remotePort;

  @override
  Future<void> get done => _done.future;

  Future<void> _start() {
    done.ignore();
    unawaited(_socket.done.then<void>((_) {}, onError: _fail));
    _plaintext.onPause = () => _transport.pause();
    _plaintext.onResume = () => _transport.resume();
    _transport = _socket.listen(
      _receive,
      onError: (Object error, StackTrace stack) => _fail(error, stack),
      onDone: _receiveEof,
    );
    _drive();
    return _handshake.future;
  }

  @override
  Stream<Uint8List> get input => this;

  void _receive(Uint8List bytes) {
    if (_closed || _peerClosed) return;
    try {
      var offset = 0;
      while (offset < bytes.length && !_peerClosed) {
        final size = _copyIn(bytes, offset);
        if (_api.feed(_tls, _buffer, size) != size) {
          throw const TlsException('Unable to read encrypted printer data.');
        }
        offset += size;
        _process();
      }
      _flushInBackground();
    } catch (error, stack) {
      _fail(error, stack);
    }
  }

  void _receiveEof() {
    if (_closed || _peerClosed) return;
    _api.inputEof(_tls);
    _drive();
  }

  void _drive() {
    try {
      _process();
      _flushInBackground();
    } catch (error, stack) {
      _fail(error, stack);
    }
  }

  void _process() {
    if (!_authenticated) {
      final status = _api.handshake(_tls);
      _drain();
      if (status < 0) {
        throw const HandshakeException(
          'Unable to authenticate the printer TLS certificate.',
        );
      }
      if (status == 0) return;
      _authenticated = true;
      _resumed = _api.sessionReused(_tls) == 1;
      _handshake.complete();
    }

    while (!_peerClosed) {
      final size = _api.read(_tls, _buffer, _recordBufferSize);
      if (size > 0) {
        if (!_plaintext.hasListener) {
          _bufferedBeforeListening += size;
          if (_bufferedBeforeListening > 64 * 1024) {
            throw const TlsException('Unexpected data from the printer.');
          }
        }
        _plaintext.add(Uint8List.fromList(_buffer.asTypedList(size)));
      }
      _drain();
      if (size > 0) continue;
      if (size == 0) return;
      if (size != -1) {
        throw const TlsException('The printer TLS stream ended unexpectedly.');
      }
      _peerClosed = true;
      _plaintext.close().ignore();
    }
  }

  @override
  void add(List<int> bytes) {
    _encode(bytes);
    _flushInBackground();
  }

  @override
  Future<void> write(List<int> bytes) async {
    _encode(bytes);
    await flush();
  }

  @override
  Future<void> flush() async {
    if (_closed) throw _failure ?? _closedStream;
    await _flushPending();
    if (_closed) throw _failure ?? _closedStream;
  }

  static const _closedStream = SocketException(
    'The printer TLS stream is closed.',
  );

  void _encode(List<int> bytes) {
    if (_closed || _closing != null || _peerClosed) {
      throw _failure ?? _closedStream;
    }
    var offset = 0;
    while (offset < bytes.length) {
      final size = _copyIn(bytes, offset);
      final written = _api.write(_tls, _buffer, size);
      _drain();
      if (written != size) {
        throw const TlsException('Unable to write encrypted printer data.');
      }
      offset += size;
    }
  }

  int _copyIn(List<int> bytes, int offset) {
    final remaining = bytes.length - offset;
    final size = remaining < _recordBufferSize ? remaining : _recordBufferSize;
    _buffer.asTypedList(size).setRange(0, size, bytes, offset);
    return size;
  }

  void _drain() {
    while (true) {
      final size = _api.drain(_tls, _buffer, _recordBufferSize);
      if (size < 0) {
        throw const TlsException('Unable to send encrypted printer data.');
      }
      if (size == 0) return;
      _outbound.add(Uint8List.fromList(_buffer.asTypedList(size)));
    }
  }

  void _flushInBackground() {
    if (_closed || _outbound.isEmpty || _flushing != null) return;
    unawaited(_flushPending().then<void>((_) {}, onError: _fail));
  }

  Future<void> _flushPending() => _flushing ??= Future.microtask(() async {
    try {
      while (!_closed && _outbound.isNotEmpty) {
        for (final record in _outbound) {
          _socket.add(record);
        }
        _outbound.clear();
        await _socket.flush();
      }
    } finally {
      _flushing = null;
    }
  });

  @override
  Future<void> close() => _closing ??= _closeOutput();

  Future<void> _closeOutput() async {
    if (_closed) return;
    final status = _api.shutdown(_tls);
    _drain();
    if (status < 0) {
      throw const TlsException('Unable to close the printer TLS stream.');
    }
    await _flushPending();
    await _socket.close();
  }

  void _fail(Object error, StackTrace stack) {
    if (_closed) return;
    _failure = error;
    if (!_handshake.isCompleted) {
      _handshake.completeError(error, stack);
    } else if (!_plaintext.isClosed) {
      _plaintext.addError(error, stack);
    }
    _done.completeError(error, stack);
    destroy();
  }

  @override
  void destroy() {
    if (_closed) return;
    _closed = true;
    if (!_done.isCompleted) _done.complete();
    if (!_handshake.isCompleted) {
      _handshake.completeError(
        const SocketException('The printer TLS connection was cancelled.'),
      );
    }
    _transport.cancel().ignore();
    _plaintext.close().ignore();
    _socket.destroy();
    _api.tlsFree(_tls);
    _outbound.clear();
    _buffer.asTypedList(_recordBufferSize).fillRange(0, _recordBufferSize, 0);
    calloc.free(_buffer);
    _onDestroy(this);
  }
}

typedef _BioNative = Int Function(Pointer<Void>, Pointer<Uint8>, Int);
typedef _BioCall = int Function(Pointer<Void>, Pointer<Uint8>, int);
typedef _TlsIntNative = Int Function(Pointer<Void>);
typedef _TlsIntCall = int Function(Pointer<Void>);
typedef _TlsVoid = Void Function(Pointer<Void>);
typedef _TlsVoidCall = void Function(Pointer<Void>);

class _FtpTlsApi {
  _FtpTlsApi(DynamicLibrary library)
    : contextNew = library
          .lookupFunction<
            Pointer<Void> Function(Pointer<Uint8>, Int),
            Pointer<Void> Function(Pointer<Uint8>, int)
          >('ms_ftp_context_new'),
      contextFree = library.lookupFunction<_TlsVoid, _TlsVoidCall>(
        'ms_ftp_context_free',
      ),
      tlsNew = library
          .lookupFunction<
            Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>, Int),
            Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>, int)
          >('ms_ftp_tls_new'),
      tlsFree = library.lookupFunction<_TlsVoid, _TlsVoidCall>(
        'ms_ftp_tls_free',
      ),
      feed = library.lookupFunction<_BioNative, _BioCall>('ms_ftp_tls_feed'),
      drain = library.lookupFunction<_BioNative, _BioCall>('ms_ftp_tls_drain'),
      read = library.lookupFunction<_BioNative, _BioCall>('ms_ftp_tls_read'),
      write = library.lookupFunction<_BioNative, _BioCall>('ms_ftp_tls_write'),
      handshake = library.lookupFunction<_TlsIntNative, _TlsIntCall>(
        'ms_ftp_tls_handshake',
      ),
      shutdown = library.lookupFunction<_TlsIntNative, _TlsIntCall>(
        'ms_ftp_tls_shutdown',
      ),
      sessionReused = library.lookupFunction<_TlsIntNative, _TlsIntCall>(
        'ms_ftp_tls_session_reused',
      ),
      inputEof = library.lookupFunction<_TlsVoid, _TlsVoidCall>(
        'ms_ftp_tls_input_eof',
      );

  final Pointer<Void> Function(Pointer<Uint8>, int) contextNew;
  final _TlsVoidCall contextFree;
  final Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>, int) tlsNew;
  final _TlsVoidCall tlsFree;
  final _BioCall feed;
  final _BioCall drain;
  final _BioCall read;
  final _BioCall write;
  final _TlsIntCall handshake;
  final _TlsIntCall shutdown;
  final _TlsIntCall sessionReused;
  final _TlsVoidCall inputEof;
}
