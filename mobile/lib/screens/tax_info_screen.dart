import "package:flutter/material.dart";
import "package:go_router/go_router.dart";
import "package:url_launcher/url_launcher.dart";

import "../core/app_theme.dart";
import "../core/widgets.dart";
import "../main.dart";

class TaxInfoScreen extends StatefulWidget {
  const TaxInfoScreen({super.key});

  @override
  State<TaxInfoScreen> createState() => _TaxInfoScreenState();
}

class _TaxInfoScreenState extends State<TaxInfoScreen> {
  String? _stateName;
  List<Map<String, dynamic>> _headlines = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final app = AppScope.of(context);
    try {
      final me = await app.client.get("/api/v1/me", bearer: app.access);
      final profile = me["profile"] as Map<String, dynamic>? ?? {};
      final location = profile["location"] as Map<String, dynamic>? ?? {};
      final posts = await app.client.get("/api/v1/posts?scope=forYou&category=employeeRights", bearer: app.access);
      if (!mounted) return;
      setState(() {
        _stateName = location["stateName"] as String? ?? location["nameEn"] as String?;
        _headlines = (posts["items"] as List? ?? []).cast<Map<String, dynamic>>().take(5).toList();
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text("Tax Info"),
          actions: const [JoinUsAction(), AlertsAction()],
          bottom: TabBar(
            indicatorColor: AppColors.of(context).saffron,
            labelColor: AppColors.of(context).text,
            unselectedLabelColor: AppColors.of(context).secondary,
            tabs: const [
              Tab(text: "News"),
              Tab(text: "Calculators"),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _heading(context, "Reviewed employee-rights headlines"),
                if (_headlines.isEmpty) const Text("Follow Employee rights on Home to get alerts when a reviewed headline is published."),
                for (final post in _headlines)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(post["title"] as String? ?? ""),
                    subtitle: Text(post["anonymous"] == true ? "Anonymous employee" : post["authorDisplayName"] as String? ?? ""),
                    onTap: () => context.push("/posts/${post["id"]}"),
                  ),
                const SizedBox(height: 16),
                _heading(context, "What changed this year"),
                const Text("• New regime standard deduction is ₹75,000."),
                const Text("• New regime rebate applies up to ₹12,00,000 of taxable income. Marginal relief above that is not calculated here."),
                const Text("• New regime slabs start at ₹4,00,000, matching the Budget 2025 estimate used on this screen."),
                _link("Union Budget", "Finance Bill and budget papers.", "https://www.indiabudget.gov.in/"),
                _link("Income Tax India", "Acts, rules, and circulars.", "https://incometaxindia.gov.in/"),
                const SizedBox(height: 16),
                _heading(context, "FY 2025-26 calendar"),
                const Text("Usual statutory dates. CBDT can extend a due date. Confirm on the e-filing portal before you act."),
                const SizedBox(height: 8),
                _when("15 Jun 2025", "Advance tax first instalment, 15%. Income-tax Act section 211."),
                _when("15 Jun 2025", "Form 16 from the employer. Income-tax Rules, rule 31."),
                _when("15 Sep 2025", "Advance tax second instalment, 45%."),
                _when("15 Dec 2025", "Advance tax third instalment, 75%."),
                _when("15 Mar 2026", "Advance tax last instalment, 100%."),
                _when("31 Jul 2026", "Usual ITR due date for individuals who are not subject to tax audit, unless CBDT notifies another date."),
                _link("e-filing portal", "AIS, Form 26AS, and the current due date.", "https://www.incometax.gov.in/iec/foportal/"),
                const SizedBox(height: 16),
                _heading(context, "Form 16 and AIS"),
                const ExpansionTile(
                  title: Text("1. Get Form 16 from your employer"),
                  children: [ListTile(subtitle: Text("Part A is TDS. Part B is salary detail. Employers issue Form 16 by 15 June for the year that ended on 31 March."))],
                ),
                const ExpansionTile(
                  title: Text("2. Open AIS and Form 26AS"),
                  children: [ListTile(subtitle: Text("AIS lists salary, interest, and TDS the department has. Form 26AS is the tax credit statement. Both are on the e-filing portal after you sign in."))],
                ),
                const ExpansionTile(
                  title: Text("3. Match salary and TDS"),
                  children: [ListTile(subtitle: Text("Compare Form 16 with AIS. A mismatch can be a delayed employer filing, interest income, or another job."))],
                ),
                _link("Income Tax e-filing", "AIS, Form 26AS, and returns.", "https://www.incometax.gov.in/iec/foportal/"),
                _link("TRACES", "Form 16 downloads for deductors.", "https://www.tdscpc.gov.in/"),
                const SizedBox(height: 16),
                _heading(context, "EPFO checklists"),
                const ExpansionTile(
                  title: Text("Transfer when you change jobs"),
                  children: [ListTile(subtitle: Text("You need an active UAN, Aadhaar seeded and verified, a bank account on the member portal, and the previous member ID. A transfer can be rejected if KYC is pending. This app does not file the claim."))],
                ),
                const ExpansionTile(
                  title: Text("Withdrawal"),
                  children: [ListTile(subtitle: Text("Full withdrawal is restricted while you are employed. After leaving, the portal lists the claim types that apply. Keep UAN, Aadhaar, PAN, and a cancelled cheque ready."))],
                ),
                _link("EPFO member portal", "Passbook, transfer, nomination, and claims.", "https://unifiedportal-mem.epfindia.gov.in/memberinterface/"),
                _link("EPFO", "Provident fund, pension, and insurance.", "https://www.epfindia.gov.in/"),
              ],
            ),
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const NoticeBanner("Choose a calculator. Figures are estimates for FY 2025-26. This app does not file a return or store salary documents."),
                _calculatorTile(context, Icons.payments_outlined, "Take-home pay", "Old and new regime, PF, 80C, and NPS", const _PayEstimate()),
                _calculatorTile(context, Icons.home_work_outlined, "HRA exemption", "Rent, metro city, and old-regime HRA", const _HraCard()),
                _calculatorTile(context, Icons.account_balance_wallet_outlined, "CTC decoder", "Gross, employer PF, and gratuity line", const _CtcCard()),
                _calculatorTile(context, Icons.handshake_outlined, "Gratuity", "Payment of Gratuity Act estimate", const _GratuityCard()),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.location_city_outlined),
                    title: const Text("Professional tax"),
                    subtitle: const Text("Use your payslip amount. No state rate is stored here."),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (context) => Scaffold(
                        appBar: AppBar(title: const Text("Professional tax")),
                        body: ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            Text(
                              _stateName == null
                                  ? "Set your state on Profile. Enter the annual professional tax from your payslip in the take-home calculator. This app does not publish a state rate."
                                  : "Your profile state is $_stateName. Enter the annual professional tax from your payslip in the take-home calculator. Rates come from the state commercial-tax or labour department, so they are not stored here.",
                            ),
                            _link("Ministry of Labour and Employment", "Central labour laws. State wages and professional tax are on state department sites.", "https://labour.gov.in/"),
                          ],
                        ),
                      ),
                    )),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Widget _calculatorTile(BuildContext context, IconData icon, String title, String subtitle, Widget child) {
  return Card(
    child: ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const NoticeBanner("This is an estimate for FY 2025-26. Confirm slabs and forms on the official sites."),
              child,
            ],
          ),
        ),
      )),
    ),
  );
}

Widget _heading(BuildContext context, String text) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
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

Widget _link(String title, String subtitle, String url) {
  return Card(
    child: ListTile(
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.open_in_new, size: 18),
      onTap: () => launchUrl(Uri.parse(url), mode: LaunchMode.inAppBrowserView),
    ),
  );
}

String rupee(int value) {
  final digits = value.abs().toString().split("").reversed.toList();
  final out = <String>[];
  for (var index = 0; index < digits.length; index++) {
    if (index == 3 || (index > 3 && (index - 3).isEven)) out.add(",");
    out.add(digits[index]);
  }
  return "${value < 0 ? "-" : ""}₹${out.reversed.join()}";
}

double money(TextEditingController controller) => double.tryParse(controller.text.replaceAll(",", "")) ?? 0;

int slab(double income, List<(double, double)> bands) {
  var remaining = income;
  var tax = 0.0;
  for (final band in bands) {
    final slice = remaining.clamp(0, band.$1);
    tax += slice * band.$2;
    remaining -= slice;
    if (remaining <= 0) break;
  }
  return (tax * 1.04).round();
}

class _PayEstimate extends StatefulWidget {
  const _PayEstimate();

  @override
  State<_PayEstimate> createState() => _PayEstimateState();
}

class _PayEstimateState extends State<_PayEstimate> {
  final _gross = TextEditingController(text: "1200000");
  final _basic = TextEditingController(text: "480000");
  final _tax = TextEditingController(text: "0");
  final _nps = TextEditingController(text: "0");

  @override
  void dispose() {
    _gross.dispose();
    _basic.dispose();
    _tax.dispose();
    _nps.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gross = money(_gross);
    final basic = money(_basic);
    final professionalTax = money(_tax);
    final nps = money(_nps).clamp(0, 50000);
    final pf = (basic * 0.12).round();
    final eightyC = pf.clamp(0, 150000);
    final leftover = (150000 - eightyC).round();
    final oldTaxable = (gross - 50000 - professionalTax - eightyC - nps).clamp(0, double.infinity);
    final newTaxable = (gross - 75000).clamp(0, double.infinity);
    var oldTax = slab(oldTaxable.toDouble(), const [(250000, 0), (250000, 0.05), (500000, 0.20), (1000000000, 0.30)]);
    var newTax = slab(newTaxable.toDouble(), const [(400000, 0), (400000, 0.05), (400000, 0.10), (400000, 0.15), (400000, 0.20), (400000, 0.25), (1000000000, 0.30)]);
    if (oldTaxable <= 500000) oldTax = 0;
    if (newTaxable <= 1200000) newTax = 0;
    final oldHome = (gross - pf - professionalTax - oldTax).round();
    final newHome = (gross - pf - professionalTax - newTax).round();
    final gap = (oldHome - newHome).abs();
    final better = oldHome == newHome ? "Both estimates match on these inputs." : oldHome > newHome ? "Old regime take-home is higher by ${rupee(gap)} on these inputs." : "New regime take-home is higher by ${rupee(gap)} on these inputs.";
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("Take-home estimate", style: Theme.of(context).textTheme.titleMedium),
            TextField(controller: _gross, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Annual gross salary"), onChanged: (_) => setState(() {})),
            TextField(controller: _basic, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Annual basic pay"), onChanged: (_) => setState(() {})),
            TextField(controller: _tax, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Annual professional tax"), onChanged: (_) => setState(() {})),
            TextField(controller: _nps, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "NPS under 80CCD(1B), max ₹50,000"), onChanged: (_) => setState(() {})),
            const SizedBox(height: 8),
            Text("Employee PF at 12% of basic: ${rupee(pf)}"),
            Text("Section 80C used by PF: ${rupee(eightyC.toInt())}. Room left: ${rupee(leftover)}."),
            Text("Old regime tax: ${rupee(oldTax)} · take-home ${rupee(oldHome)}"),
            Text("New regime tax: ${rupee(newTax)} · take-home ${rupee(newHome)}"),
            const SizedBox(height: 8),
            Text(better, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            const Text("Old regime uses a ₹50,000 standard deduction, professional tax, PF within the ₹1,50,000 section 80C cap, and optional NPS up to ₹50,000 under 80CCD(1B). New regime uses a ₹75,000 standard deduction and Budget 2025 slabs, with rebate up to ₹12,00,000 of taxable income. HRA, home-loan interest, and other 80C investments can still change the result. Marginal relief is not included. Cess is 4%."),
          ],
        ),
      ),
    );
  }
}

class _HraCard extends StatefulWidget {
  const _HraCard();

  @override
  State<_HraCard> createState() => _HraCardState();
}

class _HraCardState extends State<_HraCard> {
  final _basic = TextEditingController(text: "480000");
  final _hra = TextEditingController(text: "240000");
  final _rent = TextEditingController(text: "300000");
  bool _metro = true;

  @override
  void dispose() {
    _basic.dispose();
    _hra.dispose();
    _rent.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final basic = money(_basic);
    final hra = money(_hra);
    final rent = money(_rent);
    final excessRent = (rent - basic * 0.1).clamp(0, double.infinity);
    final cityCap = basic * (_metro ? 0.5 : 0.4);
    final exemption = [hra, excessRent, cityCap].reduce((a, b) => a < b ? a : b).round();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("HRA exemption estimate", style: Theme.of(context).textTheme.titleMedium),
            TextField(controller: _basic, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Annual basic pay"), onChanged: (_) => setState(() {})),
            TextField(controller: _hra, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Annual HRA received"), onChanged: (_) => setState(() {})),
            TextField(controller: _rent, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Annual rent paid"), onChanged: (_) => setState(() {})),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text("Metro city"),
              subtitle: const Text("Mumbai, Delhi, Kolkata, or Chennai use 50% of basic. Other cities use 40%."),
              value: _metro,
              onChanged: (value) => setState(() => _metro = value),
            ),
            Text("Estimated HRA exemption (old regime): ${rupee(exemption)}"),
            const SizedBox(height: 8),
            const Text("Exemption is the lowest of HRA received, rent minus 10% of basic, and 50% or 40% of basic. This is used in the old regime. The new regime does not allow HRA exemption."),
          ],
        ),
      ),
    );
  }
}

class _CtcCard extends StatefulWidget {
  const _CtcCard();

  @override
  State<_CtcCard> createState() => _CtcCardState();
}

class _CtcCardState extends State<_CtcCard> {
  final _ctc = TextEditingController(text: "1500000");
  final _basic = TextEditingController(text: "480000");
  final _gross = TextEditingController(text: "1200000");

  @override
  void dispose() {
    _ctc.dispose();
    _basic.dispose();
    _gross.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctc = money(_ctc);
    final basic = money(_basic);
    final gross = money(_gross);
    final employerPf = (basic * 0.12).round();
    final gratuityAccrual = (basic * 15 / 26).round();
    final explained = gross + employerPf + gratuityAccrual;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("CTC decoder", style: Theme.of(context).textTheme.titleMedium),
            TextField(controller: _ctc, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Annual CTC on the offer"), onChanged: (_) => setState(() {})),
            TextField(controller: _gross, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Annual gross paid to you"), onChanged: (_) => setState(() {})),
            TextField(controller: _basic, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Annual basic pay"), onChanged: (_) => setState(() {})),
            const SizedBox(height: 8),
            Text("Employer PF at 12% of basic: ${rupee(employerPf)}"),
            Text("Gratuity accrual using 15/26 of basic: ${rupee(gratuityAccrual)}. This is an accounting convention used in many CTCs, not a monthly payment."),
            Text("Gross + employer PF + that gratuity line: ${rupee(explained.round())}."),
            Text("Difference versus stated CTC: ${rupee((ctc - explained).round())}."),
            const SizedBox(height: 8),
            const Text("In-hand is gross minus your PF, professional tax, and TDS. CTC is not take-home pay."),
          ],
        ),
      ),
    );
  }
}

class _GratuityCard extends StatefulWidget {
  const _GratuityCard();

  @override
  State<_GratuityCard> createState() => _GratuityCardState();
}

class _GratuityCardState extends State<_GratuityCard> {
  final _wage = TextEditingController(text: "40000");
  final _years = TextEditingController(text: "5");

  @override
  void dispose() {
    _wage.dispose();
    _years.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wage = money(_wage);
    final years = money(_years);
    final eligible = years >= 5;
    final amount = (15 / 26 * wage * years.floor()).round();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("Gratuity estimate", style: Theme.of(context).textTheme.titleMedium),
            TextField(controller: _wage, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Last drawn monthly basic plus DA"), onChanged: (_) => setState(() {})),
            TextField(controller: _years, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Completed years of service"), onChanged: (_) => setState(() {})),
            const SizedBox(height: 8),
            Text(eligible ? "Payment of Gratuity Act: continuous service of five years is the usual threshold, with exceptions the Act lists, including death or disablement." : "Under five completed years, the Payment of Gratuity Act usually does not require payment, except in cases the Act lists such as death or disablement. This is not a legal opinion."),
            if (eligible) Text("Estimate using 15/26 × last drawn wages × completed years: ${rupee(amount)}."),
            const SizedBox(height: 8),
            const Text("This is not notice-period pay. Notice pay is in your employment contract. Confirm with the Act and your HR policy."),
          ],
        ),
      ),
    );
  }
}
