"""Build a remote-only client from the shared, version-controlled app sources.

Only edit the disposable tree created by build_store_client. Each boundary must
match exactly once. Source drift is a build error, never a Community fallback.
"""

from pathlib import Path

if __package__:
    from .stage_devices import isolate_devices, _replace as replace, _replace_section as cut
else:
    from stage_devices import isolate_devices, _replace as replace, _replace_section as cut


def _catalog(lib: Path):
    # No starter machine parameters are compiled into the independent app.
    # A neutral work area is needed until the first catalog has been loaded.
    path = lib / "domain/print_settings.dart"
    text = cut(path.read_text(), "  static const p1s = PrinterProfile(", "  static List<PrinterProfile>? _serverPrinters;",
               """  static const unconfigured = PrinterProfile('', '', 200, 200);
  static PrinterProfile get initialPrinter =>
      values.where((p) => p.id == 'p1s').firstOrNull ??
      values.firstOrNull ?? unconfigured;

""")
    text = replace(text, "this.vendor = 'BBL'", "this.vendor = ''")
    text = replace(text, "this.printer = PrinterProfile.p1s", "this.printer = PrinterProfile.unconfigured")
    path.write_text(text)
    for name in ("studio_controller", "printer_setup_wizard"):
        path = lib / f"features/studio/{name}.dart"
        text = path.read_text().replace("PrinterProfile.p1s", "PrinterProfile.initialPrinter")
        if name == "studio_controller":
            text = replace(text, "orElse: () => PrinterProfile.values.first,", "orElse: () => PrinterProfile.initialPrinter,")
        path.write_text(text)
    path = lib / "features/device/device_panel.dart"
    path.write_text(path.read_text().replace("PrinterProfile.p1s", "PrinterProfile.initialPrinter"))


def isolate_client(destination: Path):
    if destination.resolve() == (Path(__file__).resolve().parents[1] / "app"):
        raise ValueError("Refusing to edit the shared app")
    lib = destination / "lib"
    runner = destination / "ios/Runner"
    isolate_devices(destination)
    trust = lib / "services/bambu/lan.dart"
    text = replace(trust.read_text(), "import 'package:flutter/services.dart';", "import 'dart:typed_data';")
    text = replace(text, "import '../../store_client.dart';\n")
    text = cut(text, "  static Future<Uint8List> _loadTrustAnchors()", "  Future<PrinterSocket> open(",
               "  static Future<Uint8List> _loadTrustAnchors() => PrinterTrust.instance.load();\n\n")
    trust.write_text(text)
    main = lib / "main.dart"
    main.write_text(cut(main.read_text(), "    if (storeClient) return;", "  });\n  await LanguagePreference"))
    _catalog(lib)
    excluded = (
        "Open Bamboo Networking", "OpenBambooNetworking", "bambu:///", "BBL-Slicer/",
        "Bambu Lab P1S 0.4 nozzle", "assets/cert/", "NativeBindings", "bs_camera_",
        "bs_network", "bs_cloud", "assets/trust/", "CloudLoginController", "cloudLogin", "BambuAccount",
    )
    for path in [*lib.rglob("*.dart"), *runner.glob("*.swift"), *runner.glob("*.lproj/*.strings")]:
        text = path.read_text()
        for marker in excluded:
            if marker in text:
                raise ValueError(f"Unexpected {marker!r} in {path.relative_to(destination)}")
