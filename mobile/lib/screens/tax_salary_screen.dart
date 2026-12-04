import "package:flutter/material.dart";
import "package:go_router/go_router.dart";
import "package:url_launcher/url_launcher.dart";

import "../core/app_theme.dart";
import "../core/widgets.dart";
import "../finance/calculator_page.dart";
import "../finance/calculators.dart";
import "../finance/finance_store.dart";
import "../finance/tax_rules.dart";
import "../main.dart";
import "finance_ledgers.dart";
import "finance_tools.dart";

class TaxSalaryScreen extends StatefulWidget {
  const TaxSalaryScreen({super.key});

  @override
  State<TaxSalaryScreen> createState() => _TaxSalaryScreenState();
}

class _TaxSalaryScreenState extends State<TaxSalaryScreen> {
  List<Map<String, dynamic>> _headlines = [];
  String _query = "";
  String _category = "All";
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final client = AppScope.of(context).client;
      await FinanceStore.instance.load();
      await TaxRulesStore.instance.load(client);
      await _news();
      if (mounted) setState(() => _ready = true);
    });
  }

  Future<void> _news() async {
    try {
      final app = AppScope.of(context);
      final posts = await app.client.get("/api/v1/posts?scope=forYou&category=employeeRights", bearer: app.access);
      if (!mounted) return;
      _headlines = (posts["items"] as List? ?? []).cast<Map<String, dynamic>>().take(8).toList();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    if (!_ready) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text("Tax & Salary"),
          actions: [
            TextButton(onPressed: () => context.push("/tax-centre"), child: const Text("Tax Centre")),
            const JoinUsAction(),
            const AlertsAction(),
          ],
          bottom: TabBar(
            isScrollable: true,
            indicatorColor: colors.saffron,
            labelColor: colors.text,
            unselectedLabelColor: colors.secondary,
            tabs: const [
              Tab(text: "Overview"),
              Tab(text: "Calculators"),
              Tab(text: "Updates"),
              Tab(text: "My Tools"),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _overview(colors),
            _calculators(colors),
            _updates(),
            _tools(),
          ],
        ),
      ),
    );
  }

  Widget _overview(AppColors colors) {
    final profile = FinanceStore.instance.profile;
    final hide = FinanceStore.instance.hideAmounts;
    final takeHome = profile["takeHome"] as num?;
    final ctc = profile["ctc"] as num?;
    final payDay = profile["payDay"] as int? ?? 1;
    final now = DateTime.now();
    var next = DateTime(now.year, now.month, payDay.clamp(1, 28));
    if (!next.isAfter(now)) next = DateTime(now.year, now.month + 1, payDay.clamp(1, 28));
    final days = next.difference(now).inDays;
    String money(num? value) {
      if (value == null) return "Not set";
      if (hide) return "••••";
      return inr(value);
    }
    return ListView(
      key: const PageStorageKey("tax-overview"),
      padding: const EdgeInsets.all(16),
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text("Hide amounts"),
          value: hide,
          onChanged: (value) {
            FinanceStore.instance.hideAmounts = value;
            setState(() {});
          },
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: takeHome == null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text("Salary overview", style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 8),
                      const Text("Add an optional salary profile to see take-home, CTC, and salary day. Calculators work without it."),
                      TextButton(onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const SalaryProfilePage())).then((_) => setState(() {})), child: const Text("Add salary profile")),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text("Salary overview", style: Theme.of(context).textTheme.titleMedium),
                      Text(money(takeHome), style: Theme.of(context).textTheme.headlineSmall),
                      Text("Monthly take-home · CTC ${money(ctc)}"),
                      Text("Next salary day in $days day(s) (${next.day}/${next.month}). Mark received only if you were paid."),
                      TextButton(onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const SalaryProfilePage())).then((_) => setState(() {})), child: const Text("Edit salary profile")),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 12),
        Text("Recently used", style: Theme.of(context).textTheme.titleMedium),
        if (FinanceStore.instance.recent.isEmpty) const Text("Open a calculator and it will show up here."),
        for (final id in FinanceStore.instance.recent)
          if (calculatorById(id) != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(calculatorById(id)!.name),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(calculatorById(id)!),
            ),
        const SizedBox(height: 12),
        Text("Updates", style: Theme.of(context).textTheme.titleMedium),
        for (final post in _headlines.take(3))
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(post["title"] as String? ?? ""),
            onTap: () => context.push("/posts/${post["id"]}"),
          ),
      ],
    );
  }

  Widget _calculators(AppColors colors) {
    final categories = ["All", "Salary", "Tax", "Benefits", "Personal finance", "Everyday"];
    final favs = FinanceStore.instance.favourites;
    final filtered = calculatorCatalog.where((item) {
      if (_category != "All" && item.category != _category) return false;
      if (_query.isEmpty) return true;
      return item.name.toLowerCase().contains(_query.toLowerCase()) || item.id.toLowerCase().contains(_query.toLowerCase());
    }).toList();
    return ListView(
      key: const PageStorageKey("tax-calculators"),
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: "Search calculators"),
          onChanged: (value) => setState(() => _query = value),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final item in categories)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(label: Text(item), selected: _category == item, onSelected: (_) => setState(() => _category = item)),
                ),
            ],
          ),
        ),
        if (favs.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text("Favourites", style: Theme.of(context).textTheme.titleMedium),
          Wrap(
            spacing: 8,
            children: [
              for (final id in favs)
                if (calculatorById(id) != null)
                  ActionChip(label: Text(calculatorById(id)!.name), onPressed: () => _open(calculatorById(id)!)),
            ],
          ),
        ],
        const SizedBox(height: 8),
        GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: MediaQuery.sizeOf(context).width >= 600 ? 3 : 2,
          childAspectRatio: 1.35,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
          children: [
            for (final item in filtered)
              Card(
                child: InkWell(
                  onTap: () => _open(item),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        Text(item.summary, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: colors.secondary, fontSize: 12)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _updates() {
    return ListView(
      key: const PageStorageKey("tax-updates"),
      padding: const EdgeInsets.all(16),
      children: [
        Text("Reviewed headlines", style: Theme.of(context).textTheme.titleMedium),
        if (_headlines.isEmpty) const Text("Follow Employee rights on Home for reviewed headlines."),
        for (final post in _headlines)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(post["title"] as String? ?? ""),
            subtitle: Text(post["anonymous"] == true ? "Anonymous employee" : post["authorDisplayName"] as String? ?? ""),
            onTap: () => context.push("/posts/${post["id"]}"),
          ),
        const SizedBox(height: 16),
        Text("Published by admin", style: Theme.of(context).textTheme.titleMedium),
        if (TaxRulesStore.instance.items.isEmpty)
          const Text("No calculator rules are published yet. The phone uses the FY 2025-26 estimate built into the app.")
        else
          for (final rule in TaxRulesStore.instance.items) ...[
            Text("${rule.fyLabel} · ${rule.regime} regime"),
            if (rule.notes.isNotEmpty) Text(rule.notes),
            if (rule.sourceUrl.isNotEmpty) _link(rule.sourceName.isEmpty ? rule.sourceUrl : rule.sourceName, rule.sourceUrl),
          ],
        const SizedBox(height: 16),
        Text("What changed this year", style: Theme.of(context).textTheme.titleMedium),
        const Text("• New regime standard deduction ₹75,000 unless admin published a different figure."),
        const Text("• New regime rebate up to ₹12,00,000 taxable income unless a published rule replaces it. Marginal relief is not calculated here."),
        const Text("• New regime slabs start at ₹4,00,000 in this app’s estimate unless admin published other bands."),
        _link("Union Budget", "https://www.indiabudget.gov.in/"),
        _link("Income Tax India", "https://incometaxindia.gov.in/"),
        const SizedBox(height: 16),
        Text("FY 2025-26 calendar", style: Theme.of(context).textTheme.titleMedium),
        const Text("Usual statutory dates. CBDT can extend a due date."),
        _when("15 Jun 2025", "Advance tax 15%. Form 16 (rule 31)."),
        _when("15 Sep 2025", "Advance tax 45%."),
        _when("15 Dec 2025", "Advance tax 75%."),
        _when("15 Mar 2026", "Advance tax 100%."),
        _when("31 Jul 2026", "Usual ITR due date if you are not subject to tax audit."),
        _link("e-filing portal", "https://www.incometax.gov.in/iec/foportal/"),
        _link("EPFO", "https://www.epfindia.gov.in/"),
        _link("ESIC", "https://www.esic.gov.in/"),
      ],
    );
  }

  Widget _tools() {
    Widget tile(IconData icon, String title, String subtitle, Widget page) {
      return Card(
        child: ListTile(
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page)).then((_) => setState(() {})),
        ),
      );
    }

    return ListView(
      key: const PageStorageKey("tax-tools"),
      padding: const EdgeInsets.all(16),
      children: [
        const NoticeBanner("My Tools stay on this phone unless a future setting says otherwise. They are not part of the public feed."),
        tile(Icons.payments_outlined, "Salary profile", "Optional CTC and salary day", const SalaryProfilePage()),
        tile(Icons.receipt_long_outlined, "Expenses", "Log spending by category", const ExpenseToolPage()),
        tile(Icons.pie_chart_outline, "Budget", "Monthly cap you set", const LedgerPage(title: "Budget", storeKey: "budgets", fields: [("amount", "Monthly budget")], banner: "Compare this cap with expenses this month. Alerts are not push notifications yet.")),
        tile(Icons.schedule_outlined, "Working hours", "Personal work log", const WorkHoursPage()),
        tile(Icons.event_available_outlined, "Leave", "Personal leave log", const LeaveToolPage()),
        tile(Icons.directions_car_outlined, "Commute log", "Distance and fare you enter", const LedgerPage(title: "Commute", storeKey: "commute", fields: [("km", "km"), ("fare", "Fare")], banner: "GPS is off. You type the numbers.")),
        tile(Icons.account_balance_outlined, "Loans", "EMI and outstanding", const LedgerPage(title: "Loans", storeKey: "loans", fields: [("name", "Name"), ("emi", "EMI"), ("outstanding", "Outstanding")], banner: "Personal loan notes. This app does not pay EMIs.")),
        tile(Icons.receipt_outlined, "Bills", "Rent, utilities, subscriptions", const LedgerPage(title: "Bills", storeKey: "bills", fields: [("name", "Name"), ("amount", "Amount"), ("day", "Day of month")], banner: "Mark them here. Payments are not initiated.")),
        tile(Icons.savings_outlined, "Savings goals", "Target and current amount", const LedgerPage(title: "Savings goals", storeKey: "goals", fields: [("name", "Goal"), ("target", "Target"), ("have", "Saved")], banner: "Projections are not investment returns.")),
        tile(Icons.account_balance_wallet_outlined, "Assets", "Cash, EPF, deposits you enter", const LedgerPage(title: "Assets", storeKey: "assets", fields: [("name", "Name"), ("amount", "Amount")], banner: "No bank login. You type balances.")),
        tile(Icons.insights_outlined, "Net worth", "Assets minus loans logged", const NetWorthPage()),
        tile(Icons.compare_arrows_outlined, "Compare offers", "Up to four job offers", const JobComparePage()),
        tile(Icons.calculate_outlined, "Tax plan", "Uses your salary profile", const TaxPlanPage()),
        tile(Icons.celebration_outlined, "Holidays", "Fixed national dates", const HolidayPage()),
        tile(Icons.alarm_outlined, "Reminders", "Notes on this phone", const ReminderPage()),
      ],
    );
  }

  Future<void> _open(CalcDef calc) async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => CalculatorPage(calc: calc)));
    if (mounted) setState(() {});
  }
}

Widget _link(String title, String url) {
  return Card(
    child: ListTile(
      title: Text(title),
      trailing: const Icon(Icons.open_in_new, size: 18),
      onTap: () => launchUrl(Uri.parse(url), mode: LaunchMode.inAppBrowserView),
    ),
  );
}

Widget _when(String date, String detail) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 100, child: Text(date, style: const TextStyle(fontWeight: FontWeight.w600))),
        Expanded(child: Text(detail)),
      ],
    ),
  );
}
