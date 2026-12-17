import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:plate_studio/l10n/strings.dart';

import '../domain/printer_connection.dart';
import '../features/studio/settings_panel.dart';

/// Embedded native WebView (`WebView` on Android, `WKWebView` on iOS) used by
/// the Device tab to display printer web interfaces such as Mainsail, Fluidd,
/// OctoPrint, PrusaLink, Duet Web Control, or cloud dashboards.
class DeviceWebView extends StatefulWidget {
  final String url;
  final String title;
  final VoidCallback? onConfigure;

  const DeviceWebView({
    super.key,
    required this.url,
    required this.title,
    this.onConfigure,
  });

  @override
  State<DeviceWebView> createState() => _DeviceWebViewState();
}

class _DeviceWebViewState extends State<DeviceWebView> {
  MethodChannel? _channel;
  late final TextEditingController _urlController;
  String _currentUrl = '';
  bool _loading = false;
  int _progress = 0;
  bool _canGoBack = false;
  bool _canGoForward = false;
  String? _error;

  bool get _supportsNativeView =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  void initState() {
    super.initState();
    _currentUrl = widget.url;
    _urlController = TextEditingController(text: widget.url);
  }

  @override
  void didUpdateWidget(covariant DeviceWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _currentUrl = widget.url;
      _urlController.text = widget.url;
      _error = null;
      _canGoBack = false;
      _canGoForward = false;
      _channel?.setMethodCallHandler(null);
      _channel = null;
    }
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    _urlController.dispose();
    super.dispose();
  }

  void _onPlatformViewCreated(int id) {
    final channel = MethodChannel('plate_studio/webview/$id');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (!mounted) return;
      final args = call.arguments is Map ? call.arguments as Map : const {};
      switch (call.method) {
        case 'onProgress':
          final p = (args['progress'] as num?)?.toInt() ?? 0;
          setState(() {
            _progress = p.clamp(0, 100);
            _loading = _progress < 100;
          });
        case 'onPageStarted':
          final url = args['url'] as String? ?? _currentUrl;
          setState(() {
            _loading = true;
            _error = null;
            _currentUrl = url;
            _urlController.text = url;
            _canGoBack = args['canGoBack'] == true;
            _canGoForward = args['canGoForward'] == true;
          });
        case 'onPageFinished':
          final url = args['url'] as String? ?? _currentUrl;
          setState(() {
            _loading = false;
            _progress = 100;
            _currentUrl = url;
            _urlController.text = url;
            _canGoBack = args['canGoBack'] == true;
            _canGoForward = args['canGoForward'] == true;
          });
        case 'onError':
          setState(() {
            _loading = false;
            _error = args['message'] as String? ?? 'Could not load web UI.';
          });
      }
    });
  }

  void _invoke(String method, [Map<String, Object?>? arguments]) {
    final channel = _channel;
    if (channel == null) return;
    unawaited(
      channel.invokeMethod<void>(method, arguments).catchError((Object _) {}),
    );
  }

  void _navigateToInput() {
    final raw = _urlController.text.trim();
    if (raw.isEmpty) return;
    final approved = parsePrintHostUri(widget.url);
    var uri = parsePrintHostUri(raw);
    if (!raw.contains('://') && approved?.scheme == 'http') {
      final local = parsePrintHostUri('http://$raw');
      if (local?.origin == approved!.origin) uri = local;
    }
    if (uri == null ||
        (uri.scheme == 'http' && uri.origin != approved?.origin)) {
      setState(
        () => _error = 'Use the approved printer address or an HTTPS link.',
      );
      return;
    }
    setState(() {
      _error = null;
      _urlController.text = _currentUrl;
    });
    _invoke('loadUrl', {'url': uri.toString()});
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1F2024),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white12),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: const BoxDecoration(
              color: Color(0xFF2B2C30),
              border: Border(bottom: BorderSide(color: Colors.white12)),
            ),
            child: Row(
              children: [
                IconButton(
                  tooltip: context.tr('Back'),
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: _canGoBack ? () => _invoke('goBack') : null,
                  icon: const Icon(Icons.arrow_back),
                ),
                IconButton(
                  tooltip: context.tr('Forward'),
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: _canGoForward ? () => _invoke('goForward') : null,
                  icon: const Icon(Icons.arrow_forward),
                ),
                IconButton(
                  tooltip: context.tr('Reload'),
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    setState(() => _error = null);
                    _invoke('reload');
                  },
                  icon: const Icon(Icons.refresh),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: SizedBox(
                    height: 30,
                    child: TextField(
                      key: const Key('device-webview-url-field'),
                      controller: _urlController,
                      style: const TextStyle(fontSize: 12),
                      textInputAction: TextInputAction.go,
                      onSubmitted: (_) => _navigateToInput(),
                      decoration: InputDecoration(
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        filled: true,
                        fillColor: const Color(0xFF1E1F23),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: const BorderSide(color: Colors.white12),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: const BorderSide(color: Colors.white12),
                        ),
                        suffixIcon: IconButton(
                          tooltip: context.tr('Open URL'),
                          iconSize: 15,
                          padding: EdgeInsets.zero,
                          onPressed: _navigateToInput,
                          icon: const Icon(Icons.arrow_forward_rounded),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_loading)
            LinearProgressIndicator(
              minHeight: 2,
              value: _progress > 0 && _progress < 100 ? _progress / 100 : null,
              color: orcaAccent,
              backgroundColor: Colors.transparent,
            ),
          if (_error != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: Colors.orange.withValues(alpha: 0.14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.wifi_off,
                        size: 16,
                        color: Colors.orangeAccent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          context.tr('Could not load {0}: {1}', [
                            _currentUrl,
                            context.tr(_error!),
                          ]),
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.orangeAccent,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: () {
                          setState(() => _error = null);
                          _invoke('reload');
                        },
                        child: Text(context.tr('Retry')),
                      ),
                      if (widget.onConfigure != null)
                        TextButton(
                          onPressed: widget.onConfigure,
                          child: Text(context.tr('Wi-Fi setup')),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          Expanded(
            child: _supportsNativeView
                ? (Platform.isAndroid
                      ? AndroidView(
                          key: ValueKey('android-webview-${widget.url}'),
                          viewType: 'plate_studio/webview',
                          creationParams: {'url': widget.url},
                          creationParamsCodec: const StandardMessageCodec(),
                          onPlatformViewCreated: _onPlatformViewCreated,
                        )
                      : UiKitView(
                          key: ValueKey('ios-webview-${widget.url}'),
                          viewType: 'plate_studio/webview',
                          creationParams: {'url': widget.url},
                          creationParamsCodec: const StandardMessageCodec(),
                          onPlatformViewCreated: _onPlatformViewCreated,
                        ))
                : Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.public, size: 40, color: orcaAccent),
                          const SizedBox(height: 12),
                          Text(
                            widget.title,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _currentUrl,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.white60,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
