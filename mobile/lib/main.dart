import "package:flutter/material.dart";
import "package:go_router/go_router.dart";

import "core/app_state.dart";
import "core/app_theme.dart";
import "screens/profile_screen.dart";
import "screens/account_screens.dart";
import "screens/auth_screens.dart";
import "screens/explore_screen.dart";
import "screens/composer_screen.dart";
import "screens/feed_screens.dart";
import "screens/involved_screen.dart";
import "screens/my_state_screen.dart";
import "screens/polls_screen.dart";
import "screens/referrals_screen.dart";
import "screens/tax_centre_screen.dart";
import "screens/tax_salary_screen.dart";

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({required AppState state, required super.child, super.key}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

void main() {
  runApp(EmployeeVoiceApp(state: AppState()));
}

class EmployeeVoiceApp extends StatefulWidget {
  const EmployeeVoiceApp({super.key, required this.state});
  final AppState state;

  @override
  State<EmployeeVoiceApp> createState() => _EmployeeVoiceAppState();
}

class _EmployeeVoiceAppState extends State<EmployeeVoiceApp> {
  final _appearance = AppearanceController();
  late final BrandingController _branding = BrandingController(client: widget.state.client);

  late final GoRouter _router = GoRouter(
    initialLocation: "/welcome",
    refreshListenable: widget.state,
    redirect: (context, route) {
      if (!widget.state.ready) return null;
      final location = route.matchedLocation;
      final guestEntry = location == "/welcome" || location == "/sign-in";
      final publicInfo = location == "/community-notice" || location.startsWith("/legal/");
      if (!widget.state.signedIn && !guestEntry && !publicInfo) return "/sign-in";
      if (widget.state.signedIn && guestEntry) return "/feed";
      return null;
    },
    routes: [
      GoRoute(path: "/welcome", builder: (context, state) => const WelcomeScreen()),
      GoRoute(path: "/sign-in", builder: (context, state) => const SignInScreen()),
      GoRoute(path: "/community-notice", builder: (context, state) => const CommunityNoticeScreen()),
      GoRoute(
        path: "/legal/:slug",
        builder: (context, state) => GuidelinesScreen(initialSlug: state.pathParameters["slug"] ?? "guidelines"),
      ),
      ShellRoute(
        builder: (context, state, child) => AppShell(child: child),
        routes: [
          GoRoute(path: "/feed", builder: (context, state) => FeedScreen(initialScope: state.uri.queryParameters["scope"])),
          GoRoute(
            path: "/explore",
            builder: (context, state) => ExploreScreen(initialQuery: state.uri.queryParameters["q"] ?? ""),
          ),
          GoRoute(path: "/compose", builder: (context, state) => ComposerScreen(startAsPoll: state.uri.queryParameters["poll"] == "1")),
          GoRoute(
            path: "/posts/:id",
            builder: (context, state) => PostScreen(postId: state.pathParameters["id"]!),
          ),
          GoRoute(path: "/tax", builder: (context, state) => const TaxSalaryScreen()),
          GoRoute(
            path: "/tax-centre",
            builder: (context, state) => TaxCentreScreen(
              kind: state.uri.queryParameters["kind"] ?? "filing",
              resultSummary: state.uri.queryParameters["result"] ?? "",
            ),
          ),
          GoRoute(path: "/polls", builder: (context, state) => const PollsScreen()),
          GoRoute(path: "/state", builder: (context, state) => const MyStateScreen()),
          GoRoute(path: "/involved", builder: (context, state) => const InvolvedScreen()),
          GoRoute(path: "/alerts", builder: (context, state) => const AlertsScreen()),
          GoRoute(path: "/profile", builder: (context, state) => const ProfileScreen()),
          GoRoute(path: "/referrals", builder: (context, state) => const ReferralsScreen()),
          GoRoute(path: "/verification", builder: (context, state) => const VerificationScreen()),
          GoRoute(path: "/guidelines", builder: (context, state) => const GuidelinesScreen()),
          GoRoute(
            path: "/report/:kind/:id",
            builder: (context, state) => ReportScreen(kind: state.pathParameters["kind"]!, targetId: state.pathParameters["id"]!),
          ),
        ],
      ),
    ],
  );

  @override
  void initState() {
    super.initState();
    widget.state.bootstrap();
    _appearance.load();
    _branding.load();
  }

  @override
  void dispose() {
    _appearance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: widget.state,
      child: BrandingScope(
        controller: _branding,
        child: AppearanceScope(
          controller: _appearance,
          child: AnimatedBuilder(
            animation: Listenable.merge([_appearance, _branding]),
            builder: (context, _) {
              return MaterialApp.router(
                title: _branding.appName,
                theme: buildAppTheme(Brightness.light, _branding),
                darkTheme: buildAppTheme(Brightness.dark, _branding),
                themeMode: _appearance.mode,
                routerConfig: _router,
              );
            },
          ),
        ),
      ),
    );
  }
}

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.child});
  final Widget child;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  int? _tab(String location) {
    if (location.startsWith("/feed") || location.startsWith("/compose") || location.startsWith("/posts/")) return 0;
    if (location.startsWith("/tax")) return 1;
    if (location.startsWith("/state") || location.startsWith("/explore")) return 2;
    if (location.startsWith("/polls")) return 3;
    if (location.startsWith("/profile") || location.startsWith("/verification")) return 4;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final location = GoRouterState.of(context).uri.toString();
    final matched = _tab(location);
    if (matched != null) _index = matched;
    return Scaffold(
      body: widget.child,
      bottomNavigationBar: location.startsWith("/compose")
          ? null
          : NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (value) {
          const paths = ["/feed", "/tax", "/state", "/polls", "/profile"];
          context.go(paths[value]);
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: "Home"),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), label: "Tax & Salary"),
          NavigationDestination(icon: Icon(Icons.map_outlined), label: "My state"),
          NavigationDestination(icon: Icon(Icons.how_to_vote_outlined), label: "Poll"),
          NavigationDestination(icon: Icon(Icons.person_outline), label: "Profile"),
        ],
      ),
    );
  }
}
