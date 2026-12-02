import "tax_rules.dart";

class CalcField {
  const CalcField(this.key, this.label, {this.kind = "money", this.initial = 0});
  final String key;
  final String label;
  final String kind;
  final double initial;
}

class CalcOut {
  const CalcOut({required this.primary, required this.lines, required this.notes, this.source = ""});
  final String primary;
  final List<String> lines;
  final String notes;
  final String source;
}

class CalcDef {
  const CalcDef({
    required this.id,
    required this.name,
    required this.category,
    required this.summary,
    required this.fields,
    required this.run,
    this.verified = "FY 2025-26 estimate",
  });
  final String id;
  final String name;
  final String category;
  final String summary;
  final String verified;
  final List<CalcField> fields;
  final CalcOut Function(Map<String, double> input) run;
}

String inr(num value) {
  final digits = value.round().abs().toString().split("").reversed.toList();
  final out = <String>[];
  for (var i = 0; i < digits.length; i++) {
    if (i == 3 || (i > 3 && (i - 3).isEven)) out.add(",");
    out.add(digits[i]);
  }
  return "${value < 0 ? "-" : ""}₹${out.reversed.join()}";
}

int _slab(double income, List<(double, double)> bands) {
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

int _taxWith(String regime, double taxable, List<(double, double)> fallback, double defaultRebate) {
  final published = TaxRulesStore.instance.forRegime(regime);
  final rebate = published?.rebateLimit ?? defaultRebate;
  if (taxable <= rebate) return 0;
  final bands = published?.bands;
  return _slab(taxable, bands != null && bands.isNotEmpty ? bands : fallback);
}

int _oldTax(double taxable) {
  return _taxWith("old", taxable, const [(250000, 0), (250000, 0.05), (500000, 0.20), (1000000000, 0.30)], 500000);
}

int _newTax(double taxable) {
  return _taxWith("new", taxable, const [(400000, 0), (400000, 0.05), (400000, 0.10), (400000, 0.15), (400000, 0.20), (400000, 0.25), (1000000000, 0.30)], 1200000);
}

double n(Map<String, double> i, String key) => i[key] ?? 0;

final calculatorCatalog = <CalcDef>[
  CalcDef(
    id: "SAL-01",
    name: "Take-home pay",
    category: "Salary",
    summary: "Old and new regime take-home from CTC inputs",
    fields: const [
      CalcField("gross", "Annual gross", initial: 1200000),
      CalcField("basic", "Annual basic", initial: 480000),
      CalcField("pt", "Annual professional tax"),
      CalcField("nps", "NPS 80CCD(1B), max 50000"),
    ],
    run: (i) {
      final pf = (n(i, "basic") * 0.12).round();
      final eighty = pf.clamp(0, 150000);
      final nps = n(i, "nps").clamp(0, 50000);
      final oldStd = TaxRulesStore.instance.forRegime("old")?.standardDeduction ?? 50000;
      final newStd = TaxRulesStore.instance.forRegime("new")?.standardDeduction ?? 75000;
      final oldT = (n(i, "gross") - oldStd - n(i, "pt") - eighty - nps).clamp(0, double.infinity);
      final newT = (n(i, "gross") - newStd).clamp(0, double.infinity);
      final oldTax = _oldTax(oldT.toDouble());
      final newTax = _newTax(newT.toDouble());
      final oldHome = (n(i, "gross") - pf - n(i, "pt") - oldTax).round();
      final newHome = (n(i, "gross") - pf - n(i, "pt") - newTax).round();
      return CalcOut(
        primary: "New regime monthly ${inr(newHome / 12)}",
        lines: [
          "Old regime annual take-home ${inr(oldHome)} · tax ${inr(oldTax)}",
          "New regime annual take-home ${inr(newHome)} · tax ${inr(newTax)}",
          "Employee PF ${inr(pf)}. 80C room left ${inr(150000 - eighty)}.",
        ],
        notes: "FY 2025-26 estimate. Standard deduction ₹50,000 old / ₹75,000 new. Rebate up to ₹5 lakh old / ₹12 lakh new taxable. Marginal relief not included. Cess 4%.",
        source: "Income-tax Act slabs as used in the Budget 2025 estimate on this screen.",
      );
    },
  ),
  CalcDef(
    id: "SAL-02",
    name: "CTC decoder",
    category: "Salary",
    summary: "Separate cash pay from CTC lines",
    fields: const [
      CalcField("ctc", "Annual CTC", initial: 1500000),
      CalcField("gross", "Annual gross paid to you", initial: 1200000),
      CalcField("basic", "Annual basic", initial: 480000),
    ],
    run: (i) {
      final epf = n(i, "basic") * 0.12;
      final grat = n(i, "basic") * 15 / 26;
      return CalcOut(
        primary: "Cash gross ${inr(n(i, "gross"))}",
        lines: [
          "Employer PF 12% of basic ${inr(epf)}",
          "Gratuity accrual 15/26 of basic ${inr(grat)} (CTC convention, not monthly cash)",
          "Stated CTC minus those lines ${inr(n(i, "ctc") - n(i, "gross") - epf - grat)}",
        ],
        notes: "CTC is not take-home. In-hand is gross minus your PF, professional tax, and TDS.",
      );
    },
  ),
  CalcDef(
    id: "SAL-03",
    name: "Salary hike",
    category: "Salary",
    summary: "Percentage and rupee increase",
    fields: const [CalcField("current", "Current annual", initial: 1200000), CalcField("next", "New annual", initial: 1380000)],
    run: (i) {
      final gap = n(i, "next") - n(i, "current");
      final pct = n(i, "current") == 0 ? 0 : gap / n(i, "current") * 100;
      return CalcOut(primary: "${pct.toStringAsFixed(1)}% hike", lines: ["Monthly increase ${inr(gap / 12)}", "Annual increase ${inr(gap)}"], notes: "Compares the two amounts you entered. Tax is not recalculated here.");
    },
  ),
  CalcDef(
    id: "SAL-05",
    name: "Bonus",
    category: "Salary",
    summary: "Percentage of CTC or a fixed amount",
    fields: const [CalcField("ctc", "Annual CTC", initial: 1200000), CalcField("pct", "Bonus %", kind: "number", initial: 10), CalcField("fixed", "Or fixed bonus")],
    run: (i) {
      final amount = n(i, "fixed") > 0 ? n(i, "fixed") : n(i, "ctc") * n(i, "pct") / 100;
      return CalcOut(primary: inr(amount), lines: ["Monthly equivalent ${inr(amount / 12)}"], notes: "Performance and statutory bonus depend on your contract and the Payment of Bonus Act where it applies.");
    },
  ),
  CalcDef(
    id: "SAL-06",
    name: "Overtime pay",
    category: "Salary",
    summary: "Uses the hourly rate you enter",
    fields: const [CalcField("rate", "Hourly overtime rate"), CalcField("hours", "Overtime hours", kind: "number", initial: 10)],
    run: (i) => CalcOut(primary: inr(n(i, "rate") * n(i, "hours")), lines: const [], notes: "This uses your rate. It does not assume one overtime law for every employee."),
  ),
  CalcDef(
    id: "SAL-07",
    name: "Leave encashment",
    category: "Salary",
    summary: "Daily wage times encashable days",
    fields: const [CalcField("monthly", "Monthly basic+DA", initial: 40000), CalcField("days", "Days to encash", kind: "number", initial: 10), CalcField("monthDays", "Days in payroll month", kind: "number", initial: 30)],
    run: (i) {
      final daily = n(i, "monthDays") == 0 ? 0 : n(i, "monthly") / n(i, "monthDays");
      return CalcOut(primary: inr(daily * n(i, "days")), lines: ["Daily wage ${inr(daily)}"], notes: "Employer policy may use 26 or 30 days. Confirm the policy before relying on this.");
    },
  ),
  CalcDef(
    id: "SAL-08",
    name: "Loss of pay",
    category: "Salary",
    summary: "Unpaid leave deduction",
    fields: const [CalcField("gross", "Monthly gross", initial: 100000), CalcField("unpaid", "Unpaid days", kind: "number", initial: 2), CalcField("monthDays", "Payroll days", kind: "number", initial: 30)],
    run: (i) {
      final daily = n(i, "monthDays") == 0 ? 0 : n(i, "gross") / n(i, "monthDays");
      return CalcOut(primary: "Deduction ${inr(daily * n(i, "unpaid"))}", lines: ["Estimated pay ${inr(n(i, "gross") - daily * n(i, "unpaid"))}"], notes: "Uses the payroll-day count you entered.");
    },
  ),
  CalcDef(
    id: "SAL-09",
    name: "Notice buyout",
    category: "Salary",
    summary: "Remaining notice days times daily pay",
    fields: const [CalcField("monthly", "Monthly salary for buyout", initial: 100000), CalcField("days", "Remaining notice days", kind: "number", initial: 30), CalcField("monthDays", "Days in month", kind: "number", initial: 30)],
    run: (i) {
      final daily = n(i, "monthDays") == 0 ? 0 : n(i, "monthly") / n(i, "monthDays");
      return CalcOut(primary: inr(daily * n(i, "days")), lines: const [], notes: "Which salary components count is in your contract.");
    },
  ),
  CalcDef(
    id: "SAL-10",
    name: "Full and final",
    category: "Salary",
    summary: "Adds pending pay lines you enter",
    fields: const [
      CalcField("salary", "Pending salary"),
      CalcField("leave", "Leave encashment"),
      CalcField("gratuity", "Eligible gratuity"),
      CalcField("bonus", "Pending bonus"),
      CalcField("reimb", "Reimbursements"),
      CalcField("notice", "Notice recovery (enter positive)"),
      CalcField("other", "Other deductions"),
    ],
    run: (i) {
      final due = n(i, "salary") + n(i, "leave") + n(i, "gratuity") + n(i, "bonus") + n(i, "reimb") - n(i, "notice") - n(i, "other");
      return CalcOut(primary: inr(due), lines: const [], notes: "Worksheet only. HR and statutory dues can differ.");
    },
  ),
  CalcDef(
    id: "SAL-12",
    name: "Hourly salary",
    category: "Salary",
    summary: "Annual pay divided by hours worked",
    fields: const [CalcField("annual", "Annual take-home", initial: 900000), CalcField("hours", "Hours per week", kind: "number", initial: 40), CalcField("weeks", "Working weeks", kind: "number", initial: 52)],
    run: (i) {
      final hours = n(i, "hours") * n(i, "weeks");
      return CalcOut(primary: hours == 0 ? "—" : inr(n(i, "annual") / hours), lines: ["Hours counted ${hours.round()}"], notes: "Does not include unpaid overtime.");
    },
  ),
  CalcDef(
    id: "SAL-14",
    name: "Monthly ↔ annual",
    category: "Salary",
    summary: "Convert monthly and annual amounts",
    fields: const [CalcField("monthly", "Monthly", initial: 100000)],
    run: (i) => CalcOut(primary: "Annual ${inr(n(i, "monthly") * 12)}", lines: ["Daily at 30 days ${inr(n(i, "monthly") / 30)}"], notes: "Simple 12-month conversion."),
  ),
  CalcDef(
    id: "TAX-01",
    name: "Income tax",
    category: "Tax",
    summary: "FY 2025-26 new-regime estimate from taxable salary",
    fields: const [CalcField("taxable", "Taxable income after standard deduction", initial: 1200000)],
    run: (i) {
      final tax = _newTax(n(i, "taxable"));
      return CalcOut(primary: inr(tax), lines: ["Effective rate ${n(i, "taxable") == 0 ? 0 : (tax / n(i, "taxable") * 100).toStringAsFixed(1)}%"], notes: "New regime, rebate to ₹12 lakh taxable, no marginal relief, 4% cess. Not a filed return.", source: "Budget 2025 slabs used in this app.");
    },
  ),
  CalcDef(
    id: "TAX-02",
    name: "Old vs new regime",
    category: "Tax",
    summary: "Compare the two regime estimates",
    fields: const [CalcField("gross", "Annual gross", initial: 1200000), CalcField("basic", "Annual basic", initial: 480000), CalcField("pt", "Professional tax")],
    run: (i) {
      final pf = (n(i, "basic") * 0.12).clamp(0, 150000);
      final oldTax = _oldTax((n(i, "gross") - 50000 - n(i, "pt") - pf).clamp(0, 1e12));
      final newTax = _newTax((n(i, "gross") - 75000).clamp(0, 1e12));
      final gap = (oldTax - newTax).abs();
      return CalcOut(
        primary: oldTax <= newTax ? "Old regime lower by ${inr(gap)}" : "New regime lower by ${inr(gap)}",
        lines: ["Old tax ${inr(oldTax)}", "New tax ${inr(newTax)}"],
        notes: "HRA, 80C besides PF, and home-loan interest can still change this.",
      );
    },
  ),
  CalcDef(
    id: "TAX-03",
    name: "Monthly TDS",
    category: "Tax",
    summary: "Spread remaining tax over remaining months",
    fields: const [CalcField("annual", "Estimated annual tax"), CalcField("paid", "Tax already deducted"), CalcField("months", "Remaining payroll months", kind: "number", initial: 6)],
    run: (i) {
      final left = (n(i, "annual") - n(i, "paid")).clamp(0, double.infinity);
      final months = n(i, "months") == 0 ? 1 : n(i, "months");
      return CalcOut(primary: inr(left / months), lines: ["Remaining tax ${inr(left)}"], notes: "Employer TDS can differ. Check Form 16 and AIS.");
    },
  ),
  CalcDef(
    id: "TAX-04",
    name: "HRA exemption",
    category: "Tax",
    summary: "Lowest of three statutory tests",
    fields: const [
      CalcField("basic", "Annual basic", initial: 480000),
      CalcField("hra", "Annual HRA received", initial: 240000),
      CalcField("rent", "Annual rent paid", initial: 300000),
      CalcField("metro", "Metro city 1=yes 0=no", kind: "number", initial: 1),
    ],
    run: (i) {
      final cap = n(i, "basic") * (n(i, "metro") >= 1 ? 0.5 : 0.4);
      final excess = (n(i, "rent") - n(i, "basic") * 0.1).clamp(0, double.infinity);
      final ex = [n(i, "hra"), excess, cap].reduce((a, b) => a < b ? a : b);
      return CalcOut(primary: inr(ex), lines: const [], notes: "Old regime. Metro means Mumbai, Delhi, Kolkata, or Chennai. New regime does not allow HRA exemption.");
    },
  ),
  CalcDef(
    id: "BEN-01",
    name: "EPF contribution",
    category: "Benefits",
    summary: "12% of basic, both sides",
    fields: const [CalcField("basic", "Monthly basic+DA", initial: 40000)],
    run: (i) {
      final part = n(i, "basic") * 0.12;
      return CalcOut(primary: "Employee ${inr(part)} / month", lines: ["Employer 12% ${inr(part)}", "Annual employee ${inr(part * 12)}"], notes: "Wage ceiling and voluntary PF can change this. Confirm on the EPFO member portal.", source: "https://www.epfindia.gov.in/");
    },
  ),
  CalcDef(
    id: "BEN-02",
    name: "EPF maturity",
    category: "Benefits",
    summary: "Compound growth using the rate you enter",
    fields: const [
      CalcField("monthly", "Monthly employee+employer PF", initial: 9600),
      CalcField("years", "Years", kind: "number", initial: 20),
      CalcField("rate", "Annual rate %", kind: "number", initial: 8.25),
    ],
    run: (i) {
      final r = n(i, "rate") / 100 / 12;
      final months = n(i, "years") * 12;
      var total = 0.0;
      for (var m = 0; m < months; m++) {
        total = (total + n(i, "monthly")) * (1 + r);
      }
      return CalcOut(primary: inr(total), lines: ["Contributions ${inr(n(i, "monthly") * months)}"], notes: "Projection using your rate. EPFO notifies the interest rate; this is not a guarantee.");
    },
  ),
  CalcDef(
    id: "BEN-04",
    name: "Gratuity",
    category: "Benefits",
    summary: "Payment of Gratuity Act formula",
    fields: const [CalcField("wage", "Last monthly basic+DA", initial: 40000), CalcField("years", "Completed years", kind: "number", initial: 5)],
    run: (i) {
      final eligible = n(i, "years") >= 5;
      final amount = 15 / 26 * n(i, "wage") * n(i, "years").floor();
      return CalcOut(
        primary: eligible ? inr(amount) : "Under 5 years",
        lines: eligible ? const [] : ["Usual threshold is five years, with exceptions the Act lists."],
        notes: "15/26 × last wages × completed years. Not notice pay.",
        source: "Payment of Gratuity Act, 1972",
      );
    },
  ),
  CalcDef(
    id: "BEN-06",
    name: "NPS",
    category: "Benefits",
    summary: "Monthly contribution compounded",
    fields: const [
      CalcField("monthly", "Monthly contribution", initial: 5000),
      CalcField("years", "Years", kind: "number", initial: 25),
      CalcField("rate", "Assumed return %", kind: "number", initial: 8),
    ],
    run: (i) {
      final r = n(i, "rate") / 100 / 12;
      var total = 0.0;
      for (var m = 0; m < n(i, "years") * 12; m++) {
        total = (total + n(i, "monthly")) * (1 + r);
      }
      return CalcOut(primary: inr(total), lines: const [], notes: "Assumed return is yours. Market returns are not guaranteed. Tax benefit depends on the regime.");
    },
  ),
  CalcDef(
    id: "BEN-07",
    name: "PPF",
    category: "Benefits",
    summary: "Annual deposit compounded",
    fields: const [CalcField("annual", "Annual deposit", initial: 150000), CalcField("years", "Years", kind: "number", initial: 15), CalcField("rate", "Notified rate %", kind: "number", initial: 7.1)],
    run: (i) {
      var total = 0.0;
      for (var y = 0; y < n(i, "years"); y++) {
        total = (total + n(i, "annual")) * (1 + n(i, "rate") / 100);
      }
      return CalcOut(primary: inr(total), lines: const [], notes: "Enter the notified PPF rate. The default is a placeholder you must confirm.");
    },
  ),
  CalcDef(
    id: "BEN-08",
    name: "ESI",
    category: "Benefits",
    summary: "Uses the ceiling and rates you enter",
    fields: const [
      CalcField("wage", "Monthly wage", initial: 18000),
      CalcField("ceiling", "Wage ceiling", initial: 21000),
      CalcField("emp", "Employee %", kind: "number", initial: 0.75),
      CalcField("er", "Employer %", kind: "number", initial: 3.25),
    ],
    run: (i) {
      if (n(i, "wage") > n(i, "ceiling")) {
        return const CalcOut(primary: "Over the ceiling you entered", lines: [], notes: "Confirm current ESIC wage ceiling and rates on esic.gov.in.");
      }
      return CalcOut(
        primary: "Employee ${inr(n(i, "wage") * n(i, "emp") / 100)}",
        lines: ["Employer ${inr(n(i, "wage") * n(i, "er") / 100)}"],
        notes: "Rates and ceiling are inputs. Confirm on https://www.esic.gov.in/",
      );
    },
  ),
  CalcDef(
    id: "FIN-01",
    name: "EMI",
    category: "Personal finance",
    summary: "Reducing-balance EMI",
    fields: const [CalcField("principal", "Loan amount", initial: 2000000), CalcField("rate", "Annual interest %", kind: "number", initial: 9), CalcField("months", "Tenure months", kind: "number", initial: 240)],
    run: (i) {
      final r = n(i, "rate") / 1200;
      final m = n(i, "months");
      final emi = r == 0 ? n(i, "principal") / m : n(i, "principal") * r * pow1(1 + r, m) / (pow1(1 + r, m) - 1);
      return CalcOut(primary: inr(emi), lines: ["Total payment ${inr(emi * m)}", "Interest ${inr(emi * m - n(i, "principal"))}"], notes: "Standard reducing-balance formula. Lender rounding can differ.");
    },
  ),
  CalcDef(
    id: "FIN-05",
    name: "SIP",
    category: "Personal finance",
    summary: "Monthly SIP future value",
    fields: const [CalcField("monthly", "Monthly SIP", initial: 10000), CalcField("years", "Years", kind: "number", initial: 15), CalcField("rate", "Assumed return %", kind: "number", initial: 12)],
    run: (i) {
      final r = n(i, "rate") / 100 / 12;
      final m = n(i, "years") * 12;
      final fv = r == 0 ? n(i, "monthly") * m : n(i, "monthly") * (pow1(1 + r, m) - 1) / r * (1 + r);
      return CalcOut(primary: inr(fv), lines: ["Invested ${inr(n(i, "monthly") * m)}"], notes: "Assumed return is not a guarantee.");
    },
  ),
  CalcDef(
    id: "FIN-08",
    name: "Fixed deposit",
    category: "Personal finance",
    summary: "Compounded quarterly by default",
    fields: const [CalcField("principal", "Deposit", initial: 100000), CalcField("rate", "Annual %", kind: "number", initial: 7), CalcField("years", "Years", kind: "number", initial: 5), CalcField("n", "Compounds per year", kind: "number", initial: 4)],
    run: (i) {
      final freq = n(i, "n") == 0 ? 4 : n(i, "n");
      final fv = n(i, "principal") * pow1(1 + n(i, "rate") / 100 / freq, freq * n(i, "years"));
      return CalcOut(primary: inr(fv), lines: ["Interest ${inr(fv - n(i, "principal"))}"], notes: "Bank compounding conventions can differ.");
    },
  ),
  CalcDef(
    id: "FIN-10",
    name: "Compound interest",
    category: "Personal finance",
    summary: "A(1+r)^n",
    fields: const [CalcField("principal", "Principal", initial: 100000), CalcField("rate", "Rate %", kind: "number", initial: 8), CalcField("years", "Years", kind: "number", initial: 10)],
    run: (i) {
      final fv = n(i, "principal") * pow1(1 + n(i, "rate") / 100, n(i, "years"));
      return CalcOut(primary: inr(fv), lines: const [], notes: "Annual compounding.");
    },
  ),
  CalcDef(
    id: "FIN-11",
    name: "Simple interest",
    category: "Personal finance",
    summary: "P × r × t",
    fields: const [CalcField("principal", "Principal", initial: 100000), CalcField("rate", "Rate %", kind: "number", initial: 8), CalcField("years", "Years", kind: "number", initial: 3)],
    run: (i) {
      final interest = n(i, "principal") * n(i, "rate") / 100 * n(i, "years");
      return CalcOut(primary: inr(interest), lines: ["Amount ${inr(n(i, "principal") + interest)}"], notes: "Simple interest only.");
    },
  ),
  CalcDef(
    id: "FIN-12",
    name: "Emergency fund",
    category: "Personal finance",
    summary: "Months of essential spend",
    fields: const [CalcField("spend", "Monthly essential spend", initial: 50000), CalcField("months", "Months to cover", kind: "number", initial: 6)],
    run: (i) => CalcOut(primary: inr(n(i, "spend") * n(i, "months")), lines: const [], notes: "A common planning range is 3–12 months. This is not advice."),
  ),
  CalcDef(
    id: "FIN-18",
    name: "Savings goal",
    category: "Personal finance",
    summary: "Required monthly saving",
    fields: const [CalcField("target", "Target", initial: 500000), CalcField("have", "Already saved"), CalcField("months", "Months left", kind: "number", initial: 24)],
    run: (i) {
      final need = (n(i, "target") - n(i, "have")).clamp(0, double.infinity);
      final months = n(i, "months") == 0 ? 1 : n(i, "months");
      return CalcOut(primary: inr(need / months), lines: ["Amount still needed ${inr(need)}"], notes: "No investment return assumed.");
    },
  ),
  CalcDef(
    id: "FIN-23",
    name: "CAGR",
    category: "Personal finance",
    summary: "Compound annual growth",
    fields: const [CalcField("start", "Starting value", initial: 100000), CalcField("end", "Ending value", initial: 180000), CalcField("years", "Years", kind: "number", initial: 5)],
    run: (i) {
      if (n(i, "start") <= 0 || n(i, "years") <= 0) return const CalcOut(primary: "—", lines: [], notes: "Starting value and years must be positive.");
      final cagr = (pow1(n(i, "end") / n(i, "start"), 1 / n(i, "years")) - 1) * 100;
      return CalcOut(primary: "${cagr.toStringAsFixed(2)}%", lines: const [], notes: "Past growth is not a future return.");
    },
  ),
  CalcDef(
    id: "DAY-01",
    name: "Fuel cost",
    category: "Everyday",
    summary: "Distance, mileage, and fuel price",
    fields: const [CalcField("km", "Kilometres", kind: "number", initial: 40), CalcField("kmpl", "km per litre", kind: "number", initial: 15), CalcField("price", "Fuel ₹/litre", initial: 105), CalcField("days", "Days / month", kind: "number", initial: 22)],
    run: (i) {
      final litres = n(i, "kmpl") == 0 ? 0 : n(i, "km") / n(i, "kmpl");
      final day = litres * n(i, "price");
      return CalcOut(primary: "Monthly ${inr(day * n(i, "days"))}", lines: ["Per day ${inr(day)}"], notes: "Uses the prices you typed. No city price table is stored.");
    },
  ),
  CalcDef(
    id: "DAY-02",
    name: "Commute cost",
    category: "Everyday",
    summary: "Daily fare times working days",
    fields: const [CalcField("daily", "Daily commute cost", initial: 200), CalcField("days", "Working days", kind: "number", initial: 22), CalcField("wfh", "WFH days", kind: "number")],
    run: (i) {
      final days = (n(i, "days") - n(i, "wfh")).clamp(0, 31);
      return CalcOut(primary: inr(n(i, "daily") * days), lines: ["Annual ${inr(n(i, "daily") * days * 12)}"], notes: "Enter your fare. GPS is not used.");
    },
  ),
  CalcDef(
    id: "SAL-11",
    name: "Salary arrears",
    category: "Salary",
    summary: "Months of difference",
    fields: const [CalcField("old", "Old monthly"), CalcField("next", "New monthly"), CalcField("months", "Arrear months", kind: "number", initial: 3)],
    run: (i) => CalcOut(primary: inr((n(i, "next") - n(i, "old")) * n(i, "months")), lines: const [], notes: "TDS on arrears is not computed here."),
  ),
  CalcDef(
    id: "SAL-13",
    name: "Daily wage",
    category: "Salary",
    summary: "Monthly divided by payroll days",
    fields: const [CalcField("monthly", "Monthly pay", initial: 30000), CalcField("days", "Days", kind: "number", initial: 26)],
    run: (i) => CalcOut(primary: inr(n(i, "days") == 0 ? 0 : n(i, "monthly") / n(i, "days")), lines: const [], notes: "26 days is common for some wage calculations. Confirm the rule that applies to you."),
  ),
  CalcDef(
    id: "SAL-15",
    name: "Inflation-adjusted salary",
    category: "Salary",
    summary: "Real value after inflation you enter",
    fields: const [CalcField("salary", "Current annual", initial: 1200000), CalcField("rate", "Inflation %", kind: "number", initial: 5), CalcField("years", "Years", kind: "number", initial: 5)],
    run: (i) => CalcOut(primary: inr(n(i, "salary") / pow1(1 + n(i, "rate") / 100, n(i, "years"))), lines: const [], notes: "Uses the inflation rate you typed."),
  ),
  CalcDef(
    id: "SAL-16",
    name: "Effective hourly pay",
    category: "Salary",
    summary: "Includes commute hours you enter",
    fields: const [CalcField("monthly", "Monthly take-home", initial: 80000), CalcField("work", "Work hours / week", kind: "number", initial: 40), CalcField("commute", "Commute hours / week", kind: "number", initial: 10)],
    run: (i) {
      final hours = (n(i, "work") + n(i, "commute")) * 52 / 12;
      return CalcOut(primary: hours == 0 ? "—" : inr(n(i, "monthly") / hours), lines: const [], notes: "Counts commute as unpaid time. Not a legal overtime figure.");
    },
  ),
  CalcDef(
    id: "SAL-17",
    name: "Variable pay",
    category: "Salary",
    summary: "Percent of CTC actually paid",
    fields: const [CalcField("variable", "Variable in CTC"), CalcField("pct", "Percent paid", kind: "number", initial: 80)],
    run: (i) => CalcOut(primary: inr(n(i, "variable") * n(i, "pct") / 100), lines: const [], notes: "Payout depends on your employer’s plan."),
  ),
  CalcDef(
    id: "TAX-06",
    name: "Tax refund estimate",
    category: "Tax",
    summary: "TDS minus estimated tax",
    fields: const [CalcField("tds", "TDS already deducted"), CalcField("tax", "Estimated annual tax")],
    run: (i) {
      final gap = n(i, "tds") - n(i, "tax");
      return CalcOut(primary: gap >= 0 ? "Refund ${inr(gap)}" : "Payable ${inr(-gap)}", lines: const [], notes: "Not an ITR result. Check AIS and Form 16.");
    },
  ),
  CalcDef(
    id: "TAX-08",
    name: "Advance tax leftover",
    category: "Tax",
    summary: "Tax still to pay as advance tax",
    fields: const [CalcField("annual", "Estimated tax"), CalcField("paid", "Already paid including TDS")],
    run: (i) => CalcOut(primary: inr((n(i, "annual") - n(i, "paid")).clamp(0, 1e12)), lines: const [], notes: "Instalment dates are on the Updates tab. Confirm on the e-filing portal."),
  ),
  CalcDef(
    id: "TAX-10",
    name: "Home loan tax lines",
    category: "Tax",
    summary: "Uses the interest and principal you enter",
    fields: const [CalcField("interest", "Annual interest"), CalcField("principal", "Principal repaid")],
    run: (i) => CalcOut(
      primary: "Interest ${inr(n(i, "interest").clamp(0, 200000))} counted (cap ₹2 lakh self-occupied, if that limit applies)",
      lines: ["Principal toward 80C ${inr(n(i, "principal"))} — 80C overall cap is ₹1.5 lakh including PF."],
      notes: "Old regime. Confirm section 24 and 80C on incometaxindia.gov.in. New regime generally does not allow these.",
    ),
  ),
  CalcDef(
    id: "TAX-12",
    name: "NPS tax line",
    category: "Tax",
    summary: "80CCD(1B) extra 50,000",
    fields: const [CalcField("nps", "Your NPS this year")],
    run: (i) => CalcOut(primary: inr(n(i, "nps").clamp(0, 50000)), lines: const [], notes: "80CCD(1B) extra ₹50,000 is the cap used here. Employer NPS is separate. Confirm the regime."),
  ),
  CalcDef(
    id: "TAX-14",
    name: "Rent vs HRA",
    category: "Tax",
    summary: "Compare rent paid with HRA received",
    fields: const [CalcField("rent", "Annual rent"), CalcField("hra", "Annual HRA")],
    run: (i) => CalcOut(primary: n(i, "rent") > n(i, "hra") ? "Rent exceeds HRA by ${inr(n(i, "rent") - n(i, "hra"))}" : "HRA exceeds rent by ${inr(n(i, "hra") - n(i, "rent"))}", lines: const [], notes: "Exemption still uses the three-way HRA test."),
  ),
  CalcDef(
    id: "FIN-02",
    name: "Loan affordability",
    category: "Personal finance",
    summary: "EMI as a share of take-home",
    fields: const [CalcField("takeHome", "Monthly take-home", initial: 80000), CalcField("emi", "Proposed EMI", initial: 25000)],
    run: (i) => CalcOut(primary: "${n(i, "takeHome") == 0 ? 0 : (n(i, "emi") / n(i, "takeHome") * 100).toStringAsFixed(0)}% of take-home", lines: ["Left after EMI ${inr(n(i, "takeHome") - n(i, "emi"))}"], notes: "A planning ratio, not a lender decision."),
  ),
  CalcDef(
    id: "FIN-09",
    name: "Recurring deposit",
    category: "Personal finance",
    summary: "Monthly RD future value",
    fields: const [CalcField("monthly", "Monthly deposit", initial: 5000), CalcField("rate", "Annual %", kind: "number", initial: 7), CalcField("months", "Months", kind: "number", initial: 60)],
    run: (i) {
      final r = n(i, "rate") / 400;
      final nq = n(i, "months") / 3;
      final fv = n(i, "monthly") * (pow1(1 + r, nq) - 1) / (1 - pow1(1 + r, -1 / 3));
      return CalcOut(primary: inr(fv.isFinite ? fv : n(i, "monthly") * n(i, "months")), lines: const [], notes: "Approximate quarterly compounding. Bank RD formulas vary.");
    },
  ),
  CalcDef(
    id: "FIN-17",
    name: "Inflation",
    category: "Personal finance",
    summary: "Future cost of a purchase",
    fields: const [CalcField("today", "Today’s cost", initial: 100000), CalcField("rate", "Inflation %", kind: "number", initial: 6), CalcField("years", "Years", kind: "number", initial: 10)],
    run: (i) => CalcOut(primary: inr(n(i, "today") * pow1(1 + n(i, "rate") / 100, n(i, "years"))), lines: const [], notes: "Uses the rate you entered."),
  ),
  CalcDef(
    id: "FIN-24",
    name: "Future value",
    category: "Personal finance",
    summary: "Single sum compounded",
    fields: const [CalcField("pv", "Present value", initial: 100000), CalcField("rate", "Rate %", kind: "number", initial: 8), CalcField("years", "Years", kind: "number", initial: 10)],
    run: (i) => CalcOut(primary: inr(n(i, "pv") * pow1(1 + n(i, "rate") / 100, n(i, "years"))), lines: const [], notes: "Annual compounding."),
  ),
  CalcDef(
    id: "FIN-25",
    name: "Present value",
    category: "Personal finance",
    summary: "Discount a future amount",
    fields: const [CalcField("fv", "Future value", initial: 200000), CalcField("rate", "Rate %", kind: "number", initial: 8), CalcField("years", "Years", kind: "number", initial: 10)],
    run: (i) => CalcOut(primary: inr(n(i, "fv") / pow1(1 + n(i, "rate") / 100, n(i, "years"))), lines: const [], notes: "Annual discounting."),
  ),
  CalcDef(
    id: "DAY-03",
    name: "WFH savings",
    category: "Everyday",
    summary: "Commute avoided minus extra home cost",
    fields: const [CalcField("commute", "Daily commute"), CalcField("home", "Extra daily home cost"), CalcField("days", "WFH days / month", kind: "number", initial: 8)],
    run: (i) => CalcOut(primary: inr((n(i, "commute") - n(i, "home")) * n(i, "days")), lines: const [], notes: "Uses your costs. No city table."),
  ),
  CalcDef(
    id: "DAY-04",
    name: "Annual subscriptions",
    category: "Everyday",
    summary: "Monthly plans times 12",
    fields: const [CalcField("monthly", "Monthly subscriptions", initial: 1500)],
    run: (i) => CalcOut(primary: inr(n(i, "monthly") * 12), lines: const [], notes: "Add every recurring app and OTT you pay."),
  ),
];

double pow1(double base, double exp) {
  if (exp == 0) return 1;
  var result = 1.0;
  final n = exp.round();
  if ((exp - n).abs() < 0.0000001 && n >= 0) {
    for (var i = 0; i < n; i++) {
      result *= base;
    }
    return result;
  }
  return _powFrac(base, exp);
}

double _powFrac(double base, double exp) {
  // exp is 1/years for CAGR; use exp via e^(ln)
  if (base <= 0) return 0;
  return _exp(exp * _ln(base));
}

double _ln(double x) {
  var y = (x - 1) / (x + 1);
  var y2 = y * y;
  var sum = 0.0;
  var term = y;
  for (var i = 1; i < 40; i += 2) {
    sum += term / i;
    term *= y2;
  }
  return 2 * sum;
}

double _exp(double x) {
  var sum = 1.0;
  var term = 1.0;
  for (var i = 1; i < 40; i++) {
    term *= x / i;
    sum += term;
  }
  return sum;
}

CalcDef? calculatorById(String id) {
  for (final item in calculatorCatalog) {
    if (item.id == id) return item;
  }
  return null;
}
