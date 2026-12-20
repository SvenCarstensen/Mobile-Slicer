import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/l10n/strings.dart';
import 'package:plate_studio/services/remote_engine.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';

const _token = 'synthetic-slicing-test-token_12345';
const _jobId = '0123456789abcdef0123456789abcdef';
const _jobPath = '/v1/jobs/$_jobId';
const _version = 'OrcaSlicer 2.5.4 (test engine)';

SlicingServerConfig _config(HttpServer server) => SlicingServerConfig.parse(
  endpoint: 'http://127.0.0.1:${server.port}',
  token: _token,
  allowInsecureHttp: true,
);

Future<HttpServer> _listen(Future<void> Function(HttpRequest) handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    await handler(request);
  });
  return server;
}

Future<void> _json(
  HttpResponse response,
  Object value, {
  int status = HttpStatus.ok,
}) async {
  response.statusCode = status;
  response.headers.contentType = ContentType.json;
  response.write(jsonEncode(value));
  await response.close();
}

Map<String, Object?> _done(
  Map<String, Object?> result,
  Map<String, int> sizes,
) => {
  'state': 'done',
  'result': result,
  'files': [
    for (final entry in sizes.entries) {'name': entry.key, 'size': entry.value},
  ],
};

class _JobServer {
  _JobServer(this.status, {this.downloads = const {}, this.truncated});

  final Map<String, Object?> status;
  final Map<String, List<int>> downloads;
  final String? truncated;
  final requests = <String>[];
  final authorization = <String?>[];
  late Uint8List upload;
  late ContentType? uploadType;
  late int uploadLength;
  late RemoteEngine engine;

  Future<void> start() async {
    final server = await _listen(_handle);
    engine = RemoteEngine(_config(server));
    addTearDown(engine.cancel);
  }

  Future<void> _handle(HttpRequest request) async {
    final method = request.method;
    final path = request.uri.path;
    requests.add('$method $path');
    authorization.add(request.headers.value(HttpHeaders.authorizationHeader));

    switch ((method, path)) {
      case ('GET', '/v1/health'):
        await _json(request.response, {'protocol': 1, 'engine': _version});
      case ('POST', '/v1/jobs'):
        uploadType = request.headers.contentType;
        uploadLength = request.contentLength;
        upload = await request
            .fold(
              BytesBuilder(copy: false),
              (builder, chunk) => builder..add(chunk),
            )
            .then((builder) => builder.takeBytes());
        await _json(request.response, {
          'id': _jobId,
        }, status: HttpStatus.accepted);
      case ('GET', _jobPath):
        await _json(request.response, status);
      case ('DELETE', _jobPath):
        request.response.statusCode = HttpStatus.noContent;
        await request.response.close();
      default:
        final name = request.uri.pathSegments.last;
        final bytes = downloads[name];
        if (method != 'GET' ||
            path != '$_jobPath/files/$name' ||
            bytes == null) {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
        } else if (name == truncated) {
          // Advertise the expected length and cut the connection during transfer.
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          socket.write(
            'HTTP/1.1 200 OK\r\n'
            'Content-Length: ${bytes.length}\r\n'
            'Connection: close\r\n\r\n',
          );
          socket.add(bytes.take(bytes.length - 1).toList());
          await socket.flush();
          await socket.close();
        } else {
          request.response.contentLength = bytes.length;
          request.response.add(bytes);
          await request.response.close();
        }
    }
  }
}

void main() {
  late Directory directory;
  late File profile;
  late Float32List vertices;
  late File output;
  late File preview;
  final gcode = ascii.encode('G28\nG1 X12\n');
  final previewJson = utf8.encode('{"layers":[]}');

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('remote-engine-test-');
    addTearDown(() => directory.delete(recursive: true));
    profile = File('${directory.path}/local-profile.json');
    await profile.writeAsString('{"layer_height":0.2}');
    vertices = Float32List.fromList([0, 0, 0, 12, 0, 0, 0, 12, 0]);
    output = File('${directory.path}/plate.gcode');
    preview = File('${directory.path}/preview.json');
  });

  test(
    'probe rejects redirects without sending a request to the destination',
    () async {
      final destinationRequests = <String?>[];
      final destination = await _listen((request) async {
        destinationRequests.add(
          request.headers.value(HttpHeaders.authorizationHeader),
        );
        await _json(request.response, {'protocol': 1, 'engine': _version});
      });
      final sourceRequests = <String>[];
      final source = await _listen((request) async {
        sourceRequests.add(request.uri.path);
        await request.response.redirect(
          Uri.parse('http://127.0.0.1:${destination.port}/v1/health'),
        );
      });
      await expectLater(
        RemoteEngine.probe(_config(source)),
        throwsA(isA<RemoteEngineError>()),
      );
      expect(sourceRequests, ['/v1/health']);
      expect(destinationRequests, isEmpty);
    },
  );

  test(
    'job errors preserve server diagnostics and localize the safe fallback',
    () async {
      const detail = 'The test service could not read the supplied mesh.';
      const fallback =
          'The slicing server could not open this model or project.';
      for (final (error, expected) in [
        (detail, detail),
        ('  ', fallback),
        ('Rejected $_token', fallback),
      ]) {
        final job = _JobServer({'state': 'failed', 'error': error});
        await job.start();
        await expectLater(
          job.engine.workspace({
            'operation': 'import',
            'directory': directory.path,
          }),
          throwsA(
            isA<RemoteEngineError>().having(
              (e) => e.message,
              'message',
              expected,
            ),
          ),
        );
        expect(job.requests.last, 'DELETE $_jobPath');
      }
      for (final language in ['de', 'fr', 'es']) {
        expect(translate(language, fallback), isNot(fallback));
      }
    },
  );

  test('oversized input stops before any data leaves the tablet', () async {
    final job = _JobServer(const {});
    await job.start();
    final tooBig = File('${directory.path}/oversized.stl');
    final file = await tooBig.open(mode: FileMode.write);
    try {
      await file.truncate(100 * 1024 * 1024 + 1);
    } finally {
      await file.close();
    }
    await expectLater(
      job.engine.workspace({
        'operation': 'import',
        'directory': directory.path,
        'path': tooBig.path,
      }),
      throwsA(isA<RemoteEngineError>()),
    );
    expect(job.requests, isEmpty);
  });

  test(
    'layer events require server support before uploading the model',
    () async {
      final job = _JobServer({});
      await job.start();
      await expectLater(
        job.engine.slice(
          vertices,
          profile.path,
          '{"layer_events":[{"z":4000,"kind":"pause"}]}',
          output.path,
          (_) {},
        ),
        throwsA(
          isA<RemoteEngineError>().having(
            (error) => error.message,
            'message',
            contains('Update the slicing server'),
          ),
        ),
      );
      expect(job.requests, ['GET /v1/health']);
      expect(await output.exists(), isFalse);
    },
  );

  test(
    'legacy servers reject dense project and slice requests before transfer',
    () async {
      final mesh = File('${directory.path}/input.stl');
      await mesh.writeAsBytes([1]);
      final dense = {
        'paint': {'material': '1'},
      };
      for (final operation in ['slice', 'project', 'tablet']) {
        final job = _JobServer({});
        await job.start();
        final result = operation == 'slice'
            ? job.engine.slice(
                vertices,
                profile.path,
                jsonEncode({
                  'objects': [dense],
                }),
                output.path,
                (_) {},
              )
            : job.engine.workspace({
                'operation': 'project',
                'path': '${directory.path}/output.3mf',
                'objects': [
                  {'path': mesh.path, if (operation == 'project') ...dense},
                ],
                if (operation == 'tablet')
                  'tablet': {
                    'objects': [dense],
                  },
              });
        await expectLater(
          result,
          throwsA(
            isA<RemoteEngineError>().having(
              (error) => error.message,
              'message',
              contains('large painted regions'),
            ),
          ),
        );
        expect(job.requests, ['GET /v1/health']);
      }
    },
  );

  test(
    'slice uploads the declared bytes and saves only the requested outputs',
    () async {
      final package = File('${directory.path}/print.3mf');
      final packageBytes = [80, 75, 3, 4];
      final job = _JobServer(
        _done(
          {'path': 'f0.gcode', 'preview': 'f1.json', 'package': 'f2.3mf'},
          {
            'f0.gcode': gcode.length,
            'f1.json': previewJson.length,
            'f2.3mf': packageBytes.length,
          },
        ),
        downloads: {
          'f0.gcode': gcode,
          'f1.json': previewJson,
          'f2.3mf': packageBytes,
        },
      );
      await job.start();
      final progress = <double>[];
      expect(
        await job.engine.slice(
          vertices,
          profile.path,
          jsonEncode({'layer_height': 0.2, 'package_path': package.path}),
          output.path,
          progress.add,
          preview: preview.path,
        ),
        output.path,
      );

      expect(await output.readAsBytes(), gcode);
      expect(await preview.readAsBytes(), previewJson);
      expect(await package.readAsBytes(), packageBytes);
      expect(progress, [1]);
      expect(job.requests, [
        'GET /v1/health',
        'POST /v1/jobs',
        'GET $_jobPath',
        'GET $_jobPath/files/f0.gcode',
        'GET $_jobPath/files/f2.3mf',
        'GET $_jobPath/files/f1.json',
        'DELETE $_jobPath',
      ]);
      expect(job.authorization, everyElement('Bearer $_token'));

      final length = ByteData.sublistView(job.upload).getUint32(0, Endian.big);
      final manifestEnd = 4 + length;
      final profileBytes = await profile.readAsBytes();
      expect(job.uploadLength, job.upload.length);
      expect(job.uploadType?.mimeType, 'application/octet-stream');
      expect(jsonDecode(utf8.decode(job.upload.sublist(4, manifestEnd))), {
        'request': {
          'operation': 'slice',
          'profile': 'f0.json',
          'options': {'layer_height': 0.2},
          'package': true,
          'preview': true,
          'vertices': 'f1.bin',
        },
        'files': [
          {'name': 'f0.json', 'size': profileBytes.length},
          {'name': 'f1.bin', 'size': vertices.lengthInBytes},
        ],
      });
      expect(
        job.upload.sublist(manifestEnd, manifestEnd + profileBytes.length),
        profileBytes,
      );
      final mesh = ByteData.sublistView(
        job.upload,
        manifestEnd + profileBytes.length,
      );
      expect(
        List.generate(
          vertices.length,
          (index) => mesh.getFloat32(index * 4, Endian.little),
        ),
        vertices,
      );
    },
  );

  test(
    'cancelling an accepted job sends DELETE and leaves no output',
    () async {
      final job = _JobServer({'state': 'running', 'progress': 0.5});
      await job.start();
      final progress = <double>[];
      final slicing = job.engine.slice(
        vertices,
        profile.path,
        '{}',
        output.path,
        (value) {
          progress.add(value);
          job.engine.cancel();
        },
      );
      await expectLater(slicing, throwsA(isA<RemoteCancelled>()));
      expect(progress, [0.475]);
      expect(job.requests, [
        'GET /v1/health',
        'POST /v1/jobs',
        'GET $_jobPath',
        'DELETE $_jobPath',
      ]);
      expect(job.authorization.last, 'Bearer $_token');
      expect(await output.exists(), isFalse);
    },
  );

  test(
    'invalid output metadata is rejected before downloading files',
    () async {
      final job = _JobServer(_done({'path': 'f0.gcode'}, {'f0.gcode': 0}));
      await job.start();
      await expectLater(
        job.engine.slice(vertices, profile.path, '{}', output.path, (_) {}),
        throwsA(isA<RemoteEngineError>()),
      );
      expect(job.requests, [
        'GET /v1/health',
        'POST /v1/jobs',
        'GET $_jobPath',
        'DELETE $_jobPath',
      ]);
      expect(await output.exists(), isFalse);
    },
  );

  test(
    'workspace cannot select local paths or leave a temporary extraction',
    () async {
      final workspace = Directory('${directory.path}/local-meshes');
      final source = await File(
        '${directory.path}/input.stl',
      ).writeAsString('solid fixture');
      final untouched = await File(
        '${directory.path}/untouched.stl',
      ).writeAsString('original');
      final job = _JobServer(
        _done(
          {
            'objects': [
              {'path': untouched.path},
            ],
          },
          {'f0.stl': 48},
        ),
      );
      await job.start();
      await expectLater(
        job.engine.workspace({
          'operation': 'import',
          'path': source.path,
          'directory': workspace.path,
        }),
        throwsA(isA<RemoteEngineError>()),
      );
      expect(job.requests, [
        'GET /v1/health',
        'POST /v1/jobs',
        'GET $_jobPath',
        'DELETE $_jobPath',
      ]);
      expect(await untouched.readAsString(), 'original');
      if (await workspace.exists()) {
        expect(await workspace.list().toList(), isEmpty);
      }
    },
  );

  test(
    'a truncated download discards all staged outputs and preserves existing files',
    () async {
      await output.writeAsString('existing output');
      final job = _JobServer(
        _done(
          {'path': 'f0.gcode', 'preview': 'f1.json'},
          {'f0.gcode': gcode.length, 'f1.json': previewJson.length},
        ),
        downloads: {'f0.gcode': gcode, 'f1.json': previewJson},
        truncated: 'f1.json',
      );
      await job.start();
      await expectLater(
        job.engine.slice(
          vertices,
          profile.path,
          '{}',
          output.path,
          (_) {},
          preview: preview.path,
        ),
        throwsA(isA<RemoteEngineError>()),
      );
      expect(job.requests, [
        'GET /v1/health',
        'POST /v1/jobs',
        'GET $_jobPath',
        'GET $_jobPath/files/f0.gcode',
        'GET $_jobPath/files/f1.json',
        'DELETE $_jobPath',
      ]);
      expect(await output.readAsString(), 'existing output');
      expect(await preview.exists(), isFalse);
      expect(
        await directory.list().map((entry) => entry.path).toList(),
        unorderedEquals([profile.path, output.path]),
      );
    },
  );
}
