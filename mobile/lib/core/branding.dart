import "package:flutter/material.dart";

import "api_client.dart";
import "app_theme.dart";

class BrandingController extends ChangeNotifier {
  BrandingController({required this.client});
  final ApiClient client;

  String appName = "Employee Voice India";
  String tagline = "Listen · Engage · Empower";
  String? logoUrl;
  String? iconUrl;
  Map<String, String> palette = {};

  Future<void> load() async {
    try {
      final body = await client.get("/api/v1/app-settings");
      appName = body["appName"] as String? ?? appName;
      tagline = body["tagline"] as String? ?? tagline;
      logoUrl = body["logoUrl"] as String?;
      iconUrl = body["iconUrl"] as String?;
      final colors = body["colors"];
      if (colors is Map) {
        palette = {
          for (final entry in colors.entries)
            if (entry.value is String) entry.key.toString(): entry.value as String,
        };
      }
      notifyListeners();
    } catch (_) {}
  }

  String absolute(String? path) {
    if (path == null || path.isEmpty) return "";
    if (path.startsWith("http")) return path;
    return "${client.baseUrl}$path";
  }

  Color? _hex(String? key) {
    final raw = palette[key];
    if (raw == null || !raw.startsWith("#") || raw.length != 7) return null;
    return Color(int.parse(raw.substring(1), radix: 16) + 0xFF000000);
  }

  AppColors colors(bool dark) {
    final base = dark ? AppColors.dark : AppColors.light;
    return AppColors(
      background: dark ? base.background : (_hex("background") ?? base.background),
      card: dark ? base.card : (_hex("surface") ?? base.card),
      elevated: dark ? base.elevated : (_hex("muted") ?? base.elevated),
      accent: _hex("primary") ?? base.accent,
      saffron: _hex("accent") ?? base.saffron,
      text: dark ? base.text : (_hex("text") ?? base.text),
      secondary: dark ? base.secondary : (_hex("subtle") ?? base.secondary),
      muted: dark ? base.muted : (_hex("subtle") ?? base.muted),
      border: dark ? base.border : (_hex("border") ?? base.border),
      success: base.success,
      warning: base.warning,
      error: base.error,
      info: base.info,
    );
  }
}

class BrandingScope extends InheritedNotifier<BrandingController> {
  const BrandingScope({required BrandingController controller, required super.child, super.key}) : super(notifier: controller);

  static BrandingController of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<BrandingScope>()!.notifier!;
}

class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 36});
  final double size;

  @override
  Widget build(BuildContext context) {
    final branding = BrandingScope.of(context);
    final url = branding.absolute(branding.logoUrl);
    if (url.isNotEmpty) {
      return Image.network(url, width: size, height: size, fit: BoxFit.contain, errorBuilder: (_, __, ___) => Image.asset("assets/brand/logo.png", width: size, height: size));
    }
    return Image.asset("assets/brand/logo.png", width: size, height: size, semanticLabel: branding.appName);
  }
}
