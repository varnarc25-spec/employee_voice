import "package:flutter/material.dart";
import "package:flutter_secure_storage/flutter_secure_storage.dart";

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

  static AppColors of(BuildContext context) => Theme.of(context).brightness == Brightness.dark ? dark : light;
}

class AppearanceController extends ChangeNotifier {
  AppearanceController({FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  ThemeMode mode = ThemeMode.dark;

  Future<void> load() async {
    final saved = await _storage.read(key: "appearance");
    mode = switch (saved) {
      "light" => ThemeMode.light,
      "system" => ThemeMode.system,
      _ => ThemeMode.dark,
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

ThemeData buildAppTheme(Brightness brightness) {
  final colors = brightness == Brightness.dark ? AppColors.dark : AppColors.light;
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
          color: selected ? colors.accent : colors.muted,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(color: selected ? colors.accent : colors.muted);
      }),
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
