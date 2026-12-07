import "package:flutter/material.dart";
import "package:flutter_secure_storage/flutter_secure_storage.dart";

import "api_client.dart";

class AppColors {
  const AppColors({
    required this.background,
    required this.card,
    required this.elevated,
    required this.accent,
    required this.saffron,
    required this.text,
    required this.secondary,
    required this.muted,
    required this.border,
    required this.success,
    required this.warning,
    required this.error,
    required this.info,
  });

  final Color background;
  final Color card;
  final Color elevated;
  final Color accent;
  final Color saffron;
  final Color text;
  final Color secondary;
  final Color muted;
  final Color border;
  final Color success;
  final Color warning;
  final Color error;
  final Color info;

  static const dark = AppColors(
    background: Color(0xFF08182D),
    card: Color(0xFF122A45),
    elevated: Color(0xFF1C3650),
    accent: Color(0xFFFF9933),
    saffron: Color(0xFFFF9933),
    text: Color(0xFFF8FAFC),
    secondary: Color(0xFFA8BCD5),
    muted: Color(0xFF8296AE),
    border: Color(0xFF263B55),
    success: Color(0xFF22C55E),
    warning: Color(0xFFF59E0B),
    error: Color(0xFFDC2626),
    info: Color(0xFF60A5FA),
  );

  static const light = AppColors(
    background: Color(0xFFF5F7FB),
    card: Color(0xFFFFFFFF),
    elevated: Color(0xFFF8FAFC),
    accent: Color(0xFF12345B),
    saffron: Color(0xFFFF9933),
    text: Color(0xFF0F172A),
    secondary: Color(0xFF64748B),
    muted: Color(0xFF64748B),
    border: Color(0xFFE2E8F0),
    success: Color(0xFF15803D),
    warning: Color(0xFFB45309),
    error: Color(0xFFDC2626),
    info: Color(0xFF1D4ED8),
  );

  static AppColors of(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final branding = context.dependOnInheritedWidgetOfExactType<BrandingScope>();
    if (branding?.notifier != null) return branding!.notifier!.colors(dark);
    return dark ? AppColors.dark : AppColors.light;
  }
}

class AppearanceController extends ChangeNotifier {
  AppearanceController({FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  ThemeMode mode = ThemeMode.light;

  Future<void> load() async {
    final saved = await _storage.read(key: "appearance");
    mode = switch (saved) {
      "dark" => ThemeMode.dark,
      "system" => ThemeMode.system,
      _ => ThemeMode.light,
    };
    notifyListeners();
  }

  Future<void> setMode(ThemeMode next) async {
    mode = next;
    await _storage.write(
      key: "appearance",
      value: switch (next) {
        ThemeMode.light => "light",
        ThemeMode.system => "system",
        ThemeMode.dark => "dark",
      },
    );
    notifyListeners();
  }
}

class AppearanceScope extends InheritedNotifier<AppearanceController> {
  const AppearanceScope({required AppearanceController controller, required super.child, super.key}) : super(notifier: controller);

  static AppearanceController of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppearanceScope>()!.notifier!;
}

class BrandingController extends ChangeNotifier {
  BrandingController({required this.client});
  final ApiClient client;

  String appName = "Employee Voice India";
  String tagline = "Listen · Engage · Empower";
  String? logoUrl;
  String? iconUrl;
  String googleServerClientId = "";
  String cacheKey = "";
  Map<String, String> palette = {};

  Future<Map<String, dynamic>> readSettings() async {
    Object? last;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        return await client.get("/api/v1/app-settings");
      } catch (error) {
        last = error;
        await Future<void>.delayed(Duration(milliseconds: 500 * (attempt + 1)));
      }
    }
    throw last ?? ApiException("The server did not return sign-in settings.", 0);
  }

  Future<void> load() async {
    try {
      final body = await readSettings();
      appName = body["appName"] as String? ?? appName;
      tagline = body["tagline"] as String? ?? tagline;
      logoUrl = body["logoUrl"] as String?;
      iconUrl = body["iconUrl"] as String?;
      googleServerClientId = body["googleServerClientId"] as String? ?? "";
      cacheKey = DateTime.now().millisecondsSinceEpoch.toString();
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
    final url = path.startsWith("http") ? path : "${client.baseUrl}$path";
    if (cacheKey.isEmpty) return url;
    return "$url${url.contains("?") ? "&" : "?"}v=$cacheKey";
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
      accent: dark ? base.accent : (_hex("primary") ?? base.accent),
      saffron: dark ? base.saffron : (_hex("accent") ?? base.saffron),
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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final url = branding.absolute(branding.logoUrl ?? branding.iconUrl);
    final image = url.isNotEmpty
        ? Image.network(url, width: size, height: size, fit: BoxFit.contain, errorBuilder: (_, __, ___) => Image.asset("assets/brand/logo.png", width: size, height: size))
        : Image.asset("assets/brand/logo.png", width: size, height: size, semanticLabel: branding.appName);
    if (!dark) return image;
    return DecoratedBox(
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(size * 0.22)),
      child: Padding(padding: EdgeInsets.all(size * 0.08), child: image),
    );
  }
}

ThemeData buildAppTheme(Brightness brightness, [BrandingController? branding]) {
  final colors = branding?.colors(brightness == Brightness.dark) ?? (brightness == Brightness.dark ? AppColors.dark : AppColors.light);
  final scheme = ColorScheme(
    brightness: brightness,
    primary: colors.accent,
    onPrimary: brightness == Brightness.dark ? const Color(0xFF08182D) : Colors.white,
    secondary: colors.saffron,
    onSecondary: const Color(0xFF08182D),
    error: colors.error,
    onError: Colors.white,
    surface: colors.card,
    onSurface: colors.text,
    onSurfaceVariant: brightness == Brightness.dark ? const Color(0xFFD6E2F0) : colors.secondary,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: colors.background,
    fontFamily: "Poppins",
    appBarTheme: AppBarTheme(
      backgroundColor: colors.background,
      foregroundColor: colors.text,
      elevation: 0,
      surfaceTintColor: colors.background,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.card,
      surfaceTintColor: colors.card,
      indicatorColor: colors.saffron.withValues(alpha: brightness == Brightness.dark ? 0.28 : 0.22),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontFamily: "Poppins",
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? colors.saffron : (brightness == Brightness.dark ? const Color(0xFFD6E2F0) : colors.muted),
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(color: selected ? colors.saffron : (brightness == Brightness.dark ? const Color(0xFFD6E2F0) : colors.muted));
      }),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: brightness == Brightness.dark ? colors.saffron : colors.accent,
        textStyle: const TextStyle(fontFamily: "Poppins", fontWeight: FontWeight.w600),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        backgroundColor: colors.accent,
        foregroundColor: brightness == Brightness.dark ? const Color(0xFF08182D) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontFamily: "Poppins", fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: colors.text,
        side: BorderSide(color: colors.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    dividerColor: colors.border,
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: colors.elevated, contentTextStyle: TextStyle(color: colors.text, fontFamily: "Poppins")),
  );
}
