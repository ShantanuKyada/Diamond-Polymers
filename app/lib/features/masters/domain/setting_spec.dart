/// What kind of thing a configuration value is (A42).
///
/// Every setting is stored as text — the database reads and interprets it, and
/// that is the right design for a key-value table. It is the wrong thing to
/// *show* somebody: a free text box for a true/false switch invites "yes",
/// "TRUE", "1" and a typo, each of which silently falls back to the default
/// the next time the database reads it, with nothing to say so.
///
/// So the screen asks the right question for each one. Anything not listed
/// here still gets a text box, so a setting added by a later migration keeps
/// working without an app release.
enum SettingKind { toggle, choice, number, text, multiline }

/// One option in a [SettingKind.choice].
class SettingOption {
  const SettingOption(this.value, this.label, [this.note]);

  /// Exactly what is stored. The database matches on this, so it is never
  /// prettified.
  final String value;

  final String label;
  final String? note;
}

class SettingSpec {
  const SettingSpec({
    required this.kind,
    this.label,
    this.options = const [],
    this.min,
    this.max,
    this.suffix,
    this.hint,
  });

  final SettingKind kind;

  /// Overrides the name derived from the key, where the derived one reads
  /// badly — "Factory gstin" rather than "GSTIN".
  final String? label;

  final List<SettingOption> options;
  final num? min;
  final num? max;
  final String? suffix;
  final String? hint;

  /// What a setting is, by key.
  ///
  /// Keys not in here fall through to a plain text box. That is deliberate: a
  /// migration can add a setting and the app will still let somebody edit it,
  /// just without the typed control.
  static const Map<String, SettingSpec> byKey = {
    // ---- Switches ----------------------------------------------------------
    'enforce_machine_product': SettingSpec(
      kind: SettingKind.toggle,
      label: 'Only run configured products',
      options: [
        SettingOption('true', 'Refuse',
            'A machine cannot record a product it is not set up for.'),
        SettingOption('false', 'Allow',
            'Any machine can record any product.'),
      ],
    ),
    'production_requires_batch': SettingSpec(
      kind: SettingKind.toggle,
      label: 'Production needs a material batch',
      options: [
        SettingOption('true', 'Required',
            'A run must name the batch that fed it.'),
        SettingOption('false', 'Optional',
            'A run may be recorded without one.'),
      ],
    ),
    'payroll_recover_advances': SettingSpec(
      kind: SettingKind.toggle,
      label: 'Recover advances from pay',
      options: [
        SettingOption('true', 'Recover',
            'Advances come off the next payslip, never below zero.'),
        SettingOption('false', 'Leave outstanding',
            'Advances are settled some other way.'),
      ],
    ),

    // ---- Choices -----------------------------------------------------------
    'factory_timezone': SettingSpec(
      kind: SettingKind.choice,
      label: 'Factory timezone',
      options: [
        SettingOption('Asia/Kolkata', 'India (IST)'),
        SettingOption('Asia/Dubai', 'Gulf (GST)'),
        SettingOption('Asia/Singapore', 'Singapore'),
        SettingOption('Europe/London', 'United Kingdom'),
        SettingOption('UTC', 'UTC'),
      ],
      hint: 'Decides which day an entry and a report belong to.',
    ),
    'currency_symbol': SettingSpec(
      kind: SettingKind.choice,
      label: 'Currency',
      options: [
        SettingOption('₹', 'Rupee  ₹'),
        SettingOption(r'$', r'Dollar  $'),
        SettingOption('€', 'Euro  €'),
        SettingOption('£', 'Pound  £'),
      ],
      hint: 'Salary slips print the rupee as "Rs."',
    ),
    'production_wastage_unit': SettingSpec(
      kind: SettingKind.choice,
      label: 'Wastage unit',
      options: [
        SettingOption('kg', 'Kilograms'),
        SettingOption('g', 'Grams'),
      ],
      hint: 'Changes the label only. Nothing already saved is converted.',
    ),

    // ---- Numbers -----------------------------------------------------------
    'shred_recovery_tolerance_pct': SettingSpec(
      kind: SettingKind.number,
      label: 'Shred recovery tolerance',
      min: 0,
      max: 100,
      suffix: '%',
      hint: 'How much heavier than the bundle its shred may weigh.',
    ),
    'entry_backdating_days': SettingSpec(
      kind: SettingKind.number,
      label: 'How far back an entry may be dated',
      min: 0,
      max: 365,
      suffix: 'days',
      hint: '0 means today only.',
    ),

    // ---- Text --------------------------------------------------------------
    'factory_name': SettingSpec(kind: SettingKind.text),
    'factory_phone': SettingSpec(kind: SettingKind.text),
    'factory_gstin': SettingSpec(kind: SettingKind.text, label: 'Factory GSTIN'),
    'challan_prefix': SettingSpec(
      kind: SettingKind.text,
      hint: 'Starts every challan number, as in DC-20260115-A1B2.',
    ),
    'factory_address': SettingSpec(
      kind: SettingKind.multiline,
      hint: 'Printed on every challan and salary slip.',
    ),
    'challan_footer': SettingSpec(kind: SettingKind.multiline),
    'salary_slip_footer': SettingSpec(kind: SettingKind.multiline),
  };

  /// Settings nobody should be offered.
  ///
  /// `reusable_wastage_mode` has one value the database accepts, SEPARATE; any
  /// other stops reusable wastage from being used at all (A9). It showed as a
  /// raw word beside a text box, which is an invitation to break it.
  static const hidden = {'reusable_wastage_mode'};

  static bool isKnown(String key) => byKey.containsKey(key);

  static SettingSpec forKey(String key) =>
      byKey[key] ?? const SettingSpec(kind: SettingKind.text);

  /// The label a stored value should be shown as, where the choice is known.
  /// Falls back to the raw value, so a setting holding something unexpected
  /// shows what it actually holds rather than hiding it.
  String labelFor(String value) {
    for (final option in options) {
      if (option.value == value) return option.label;
    }
    if (value.isEmpty) return 'Not set';
    return suffix == null ? value : '$value $suffix';
  }
}
