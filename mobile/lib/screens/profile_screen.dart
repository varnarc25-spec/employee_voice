import "dart:convert";
import "dart:io";

import "package:flutter/material.dart";
import "package:flutter_secure_storage/flutter_secure_storage.dart";
import "package:go_router/go_router.dart";
import "package:image_picker/image_picker.dart";

import "selfie_screen.dart";
import "../core/app_theme.dart";
import "../core/rules.dart";
import "../core/widgets.dart";
import "../main.dart";

class _PlaceOption {
  const _PlaceOption(this.code, this.name);
  final int code;
  final String name;
}

class _Nominee {
  const _Nominee({required this.name, required this.party, required this.votes});
  final String name;
  final String party;
  final num? votes;
}

const _experienceOptions = {
  "unspecified": "Prefer not to say",
  "y0To2": "0 to 2 years",
  "y3To5": "3 to 5 years",
  "y6To10": "6 to 10 years",
  "y11To15": "11 to 15 years",
  "y16Plus": "16 years or more",
};

const _languageOptions = {
  "en": "English",
  "hi": "Hindi",
  "te": "Telugu",
  "ta": "Tamil",
  "kn": "Kannada",
  "ml": "Malayalam",
};

const _industryOptions = {
  "unspecified": "Prefer not to say",
  "softwareServices": "Software services",
  "productIt": "Product IT",
  "bpoKpo": "BPO or KPO",
  "fintech": "Fintech",
  "healthtech": "Healthtech",
  "edtech": "Edtech",
  "otherIt": "Other IT",
};

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  static const _cacheKey = "profile_cache_v1";
  final _cache = const FlutterSecureStorage();
  final _page = PageController();
  int _tab = 0;
  bool _loading = true;
  String? _error;
  String _name = "";
  String _city = "";
  String _bio = "";
  String _language = "en";
  String? _photoUrl;
  int _photoVersion = 0;
  String? _createdAt;
  String _experience = "unspecified";
  String _industry = "unspecified";
  String? _email;
  String? _phone;
  String _verification = "unverified";
  int _unread = 0;
  List<_PlaceOption> _states = [];
  List<_PlaceOption> _districts = [];
  List<_PlaceOption> _subDistricts = [];
  List<_PlaceOption> _villages = [];
  int? _stateCode;
  int? _districtCode;
  int? _subDistrictCode;
  int? _villageCode;
  String? _stateName;
  String? _districtName;
  String? _subDistrictName;
  String? _villageName;
  bool _electionLoading = false;
  bool _electionMatched = false;
  String? _electionMessage;
  String? _electionName;
  int? _electionYear;
  String? _constituency;
  int? _constituencyNumber;
  String? _winner;
  String? _winnerParty;
  List<_Nominee> _nominees = [];
  bool _replies = true;
  bool _announcements = true;
  bool _polls = true;
  bool _prefsLoaded = false;
  List<Map<String, dynamic>> _sessions = [];
  Map<String, dynamic> _activity = {};
  Map<String, dynamic> _privacy = {};
  Map<String, dynamic> _civic = {};
  int _blocked = 0;
  int _reports = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  int? _asInt(Object? value) => value is int ? value : value is num ? value.toInt() : null;

  Future<bool> _showLocalProfile() async {
    final raw = await _cache.read(key: _cacheKey);
    if (raw == null || raw.isEmpty || !mounted) return false;
    final saved = jsonDecode(raw);
    if (saved is! Map) return false;
    final profile = Map<String, dynamic>.from(saved);
    _name = profile["displayName"] as String? ?? _name;
    _city = profile["city"] as String? ?? "";
    _bio = profile["bio"] as String? ?? "";
    _language = profile["preferredLanguage"] as String? ?? "en";
    _photoUrl = profile["photoUrl"] as String?;
    _experience = profile["experienceBand"] as String? ?? _experience;
    _industry = profile["industry"] as String? ?? _industry;
    _verification = profile["verification"] as String? ?? _verification;
    _email = profile["email"] as String?;
    _phone = profile["phone"] as String?;
    _createdAt = profile["createdAt"] as String?;
    _stateCode = _asInt(profile["stateCode"]);
    _districtCode = _asInt(profile["districtCode"]);
    _subDistrictCode = _asInt(profile["subDistrictCode"]);
    _villageCode = _asInt(profile["villageCode"]);
    _stateName = profile["stateName"] as String?;
    _districtName = profile["districtName"] as String?;
    _subDistrictName = profile["subDistrictName"] as String?;
    _villageName = profile["villageName"] as String?;
    final election = profile["election"];
    if (election is Map) _applyElection(Map<String, dynamic>.from(election));
    return true;
  }

  Map<String, dynamic> _localProfile() {
    return {
      "displayName": _name,
      "city": _city,
      "bio": _bio,
      "preferredLanguage": _language,
      "photoUrl": _photoUrl,
      "experienceBand": _experience,
      "industry": _industry,
      "verification": _verification,
      "email": _email,
      "phone": _phone,
      "createdAt": _createdAt,
      "stateCode": _stateCode,
      "districtCode": _districtCode,
      "subDistrictCode": _subDistrictCode,
      "villageCode": _villageCode,
      "stateName": _stateName ?? _placeName(_states, _stateCode),
      "districtName": _districtName ?? _placeName(_districts, _districtCode),
      "subDistrictName": _subDistrictName ?? _placeName(_subDistricts, _subDistrictCode),
      "villageName": _villageName,
      "election": {
        "matched": _electionMatched,
        "message": _electionMessage,
        "election": _electionName,
        "year": _electionYear,
        "constituencyName": _constituency,
        "constituencyNumber": _constituencyNumber,
        "winner": _winner,
        "party": _winnerParty,
        "nominees": [for (final person in _nominees) {"name": person.name, "party": person.party, "votes": person.votes}],
      },
    };
  }

  Future<void> _storeLocalProfile() async {
    _stateName = _placeName(_states, _stateCode) ?? _stateName;
    _districtName = _placeName(_districts, _districtCode) ?? _districtName;
    _subDistrictName = _placeName(_subDistricts, _subDistrictCode) ?? _subDistrictName;
    await _cache.write(key: _cacheKey, value: jsonEncode(_localProfile()));
  }

  Future<void> _load() async {
    if (await _showLocalProfile()) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    await _loadFromServer();
  }

  Future<void> _loadFromServer() async {
    final state = AppScope.of(context);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final me = await state.client.get("/api/v1/me", bearer: state.access);
      final profile = me["profile"] as Map<String, dynamic>? ?? {};
      final location = profile["location"] as Map<String, dynamic>? ?? {};
      final verification = me["verification"] as Map<String, dynamic>? ?? {};
      final states = await state.client.get("/api/v1/locations/states", bearer: state.access);
      final notes = await state.client.get("/api/v1/notifications", bearer: state.access);
      if (!mounted) return;
      _name = profile["displayName"] as String? ?? "";
      _city = profile["city"] as String? ?? "";
      _bio = profile["bio"] as String? ?? "";
      _language = profile["preferredLanguage"] as String? ?? "en";
      _photoUrl = profile["photoUrl"] as String?;
      _createdAt = me["createdAt"] as String?;
      final activity = await state.client.get("/api/v1/me/activity", bearer: state.access);
      final privacy = await state.client.get("/api/v1/me/privacy", bearer: state.access);
      final blocks = await state.client.get("/api/v1/blocks", bearer: state.access);
      final reports = await state.client.get("/api/v1/reports/mine", bearer: state.access);
      _experience = profile["experienceBand"] as String? ?? _experience;
      _industry = profile["industry"] as String? ?? _industry;
      _email = me["email"] as String?;
      _phone = me["phone"] as String?;
      _stateCode = location["stateCode"] as int?;
      _districtCode = location["districtCode"] as int?;
      _subDistrictCode = location["subDistrictCode"] as int?;
      _villageCode = location["villageCode"] as int?;
      _villageName = location["villageName"] as String?;
      _states = _places(states);
      _unread = (notes["items"] as List? ?? []).where((item) => item is Map && item["isRead"] != true).length;
      _activity = activity;
      _privacy = privacy;
      _blocked = (blocks["items"] as List? ?? []).length;
      _reports = (reports["items"] as List? ?? []).length;
      if (_stateCode != null) await _loadDistricts(keepChildren: true);
      if (_districtCode != null) await _loadSubDistricts(keepChildren: true);
      if (_subDistrictCode != null) await _loadVillages("");
      _verification = verification["status"] as String? ?? "unverified";
      if (_villageCode != null) {
        await _loadElection();
      } else {
        _clearElection();
      }
      await _storeLocalProfile();
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<_PlaceOption> _places(Map<String, dynamic> body) {
    final items = (body["items"] as List? ?? []).cast<Map<String, dynamic>>();
    return items.map((item) => _PlaceOption(item["lgdCode"] as int, item["nameEn"] as String)).toList();
  }

  String? _placeName(List<_PlaceOption> options, int? code) {
    for (final option in options) {
      if (option.code == code) return option.name;
    }
    return null;
  }

  Future<void> _loadDistricts({bool keepChildren = false}) async {
    final state = AppScope.of(context);
    if (!keepChildren) {
      _districtCode = null;
      _subDistrictCode = null;
      _villageCode = null;
      _villageName = null;
      _clearElection();
      _subDistricts = [];
      _villages = [];
    }
    if (_stateCode == null) {
      _districts = [];
      return;
    }
    final body = await state.client.get("/api/v1/locations/districts?stateCode=$_stateCode", bearer: state.access);
    _districts = _places(body);
  }

  Future<void> _loadSubDistricts({bool keepChildren = false}) async {
    final state = AppScope.of(context);
    if (!keepChildren) {
      _subDistrictCode = null;
      _villageCode = null;
      _villageName = null;
      _clearElection();
      _villages = [];
    }
    if (_districtCode == null) {
      _subDistricts = [];
      return;
    }
    final body = await state.client.get("/api/v1/locations/sub-districts?districtCode=$_districtCode", bearer: state.access);
    _subDistricts = _places(body);
  }

  Future<void> _loadVillages(String query) async {
    final state = AppScope.of(context);
    if (_subDistrictCode == null) {
      _villages = [];
      return;
    }
    final path = query.trim().isEmpty
        ? "/api/v1/locations/villages?subDistrictCode=$_subDistrictCode"
        : "/api/v1/locations/villages?subDistrictCode=$_subDistrictCode&q=${Uri.encodeQueryComponent(query.trim())}";
    final body = await state.client.get(path, bearer: state.access);
    final villages = _places(body);
    if (_villageCode != null && _villageName != null && villages.every((item) => item.code != _villageCode)) {
      villages.insert(0, _PlaceOption(_villageCode!, _villageName!));
    }
    _villages = villages;
  }

  void _clearElection() {
    _electionMatched = false;
    _electionMessage = null;
    _electionName = null;
    _electionYear = null;
    _constituency = null;
    _constituencyNumber = null;
    _winner = null;
    _winnerParty = null;
    _nominees = [];
  }

  Future<void> _loadCivic() async {
    final state = AppScope.of(context);
    try {
      final body = await state.client.get("/api/v1/me/civic", bearer: state.access);
      if (mounted) setState(() => _civic = body);
    } catch (_) {}
  }

  void _applyElection(Map<String, dynamic> body) {
    _electionMatched = body["matched"] == true;
    _electionMessage = body["message"] as String?;
    _electionName = body["election"] as String?;
    _electionYear = _asInt(body["year"]);
    _constituency = body["constituencyName"] as String?;
    _constituencyNumber = _asInt(body["constituencyNumber"]);
    _winner = body["winner"] as String?;
    _winnerParty = body["party"] as String?;
    _nominees = (body["nominees"] as List? ?? []).whereType<Map>().map((person) {
      final votes = person["votes"];
      return _Nominee(
        name: person["name"] as String? ?? "",
        party: person["party"] as String? ?? "",
        votes: votes is num ? votes : null,
      );
    }).where((person) => person.name.trim().isNotEmpty).toList();
  }

  Future<void> _refreshStoredElection() async {
    await _loadElection();
    if (_electionMatched) await _storeLocalProfile();
  }

  Future<void> _loadElection() async {
    final requested = _villageCode;
    if (requested == null) {
      _clearElection();
      if (mounted) setState(() {});
      return;
    }
    final state = AppScope.of(context);
    if (mounted) setState(() => _electionLoading = true);
    try {
      final body = await state.client.get("/api/v1/locations/villages/$requested/election", bearer: state.access);
      if (!mounted || _villageCode != requested) return;
      _applyElection(body);
    } catch (error) {
      if (!mounted) return;
      _electionMatched = false;
      _electionMessage = error.toString();
      _nominees = [];
    } finally {
      if (mounted) setState(() => _electionLoading = false);
    }
  }

  Future<void> _saveProfile() async {
    final state = AppScope.of(context);
    await state.client.put("/api/v1/me/profile", {
      "displayName": _name.trim(),
      "city": _city.trim().isEmpty ? null : _city.trim(),
      "bio": _bio.trim().isEmpty ? null : _bio.trim(),
      "preferredLanguage": _language,
      "photoUrl": _photoUrl,
      "experienceBand": _experience,
      "industry": _industry,
      "stateCode": _stateCode,
      "districtCode": _districtCode,
      "subDistrictCode": _subDistrictCode,
      "villageCode": _villageCode,
    }, bearer: state.access);
    final me = await state.client.get("/api/v1/me", bearer: state.access);
    final profile = me["profile"] as Map<String, dynamic>? ?? {};
    final location = profile["location"] as Map<String, dynamic>? ?? {};
    _name = profile["displayName"] as String? ?? _name;
    _city = profile["city"] as String? ?? "";
    _bio = profile["bio"] as String? ?? "";
    _language = profile["preferredLanguage"] as String? ?? _language;
    _photoUrl = profile["photoUrl"] as String?;
    _experience = profile["experienceBand"] as String? ?? _experience;
    _industry = profile["industry"] as String? ?? _industry;
    _stateCode = _asInt(location["stateCode"]);
    _districtCode = _asInt(location["districtCode"]);
    _subDistrictCode = _asInt(location["subDistrictCode"]);
    _villageCode = _asInt(location["villageCode"]);
    _stateName = location["stateName"] as String?;
    _districtName = location["districtName"] as String?;
    _subDistrictName = location["subDistrictName"] as String?;
    _villageName = location["villageName"] as String?;
    await _loadElection();
    await _storeLocalProfile();
  }

  Future<void> _ensurePrefs() async {
    if (_prefsLoaded) return;
    final state = AppScope.of(context);
    final prefs = await state.client.get("/api/v1/me/notification-preferences", bearer: state.access);
    final sessions = await state.client.get("/api/v1/me/sessions", bearer: state.access);
    if (!mounted) return;
    setState(() {
      _replies = prefs["repliesEnabled"] == true;
      _announcements = prefs["announcementsEnabled"] == true;
      _polls = prefs["pollDeadlinesEnabled"] == true;
      _sessions = (sessions["items"] as List? ?? []).whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
      _prefsLoaded = true;
    });
  }

  Future<void> _savePrefs() async {
    final state = AppScope.of(context);
    await state.client.put("/api/v1/me/notification-preferences", {
      "repliesEnabled": _replies,
      "announcementsEnabled": _announcements,
      "pollDeadlinesEnabled": _polls,
    }, bearer: state.access);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Notification settings saved.")));
  }

  void _selectTab(int index) {
    setState(() => _tab = index);
    _page.animateToPage(index, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    if (index == 1) {
      _loadCivic();
      if (!_electionMatched) _refreshStoredElection();
    }
    if (index == 3) _ensurePrefs();
  }

  String _verificationLabel(String status) {
    return switch (status) {
      "verified" => "Verified",
      "pending" => "Verification pending",
      "rejected" => "Verification rejected",
      "expired" => "Verification expired",
      _ => "Not verified",
    };
  }

  Color _verificationColor(AppColors colors) {
    return switch (_verification) {
      "verified" => colors.success,
      "pending" => colors.warning,
      "rejected" || "expired" => colors.error,
      _ => colors.saffron,
    };
  }

  String _initials() {
    final parts = _name.trim().split(RegExp(r"\s+")).where((part) => part.isNotEmpty).toList();
    if (parts.isEmpty) return "EV";
    if (parts.length == 1) return parts.first.characters.take(2).toString().toUpperCase();
    return (parts.first.characters.first + parts.last.characters.first).toUpperCase();
  }

  String _maskPhone(String? phone) {
    if (phone == null || phone.length < 4) return "Not on file";
    return "•••• ${phone.substring(phone.length - 4)}";
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Scaffold(
      backgroundColor: colors.background,
      body: StatusBody(
        loading: _loading,
        error: _error,
        onRetry: _load,
        child: SafeArea(
          child: Column(
            children: [
              _header(colors),
              Expanded(
                child: PageView(
                  controller: _page,
                  onPageChanged: (index) {
                    setState(() => _tab = index);
                    if (index == 1) {
                      _loadCivic();
                      if (!_electionMatched) _refreshStoredElection();
                    }
                    if (index == 3) _ensurePrefs();
                  },
                  children: [
                    _profileTab(colors),
                    _electionTab(colors),
                    _privacyTab(colors),
                    _accountTab(colors),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(AppColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const BrandLogo(size: 36),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(BrandingScope.of(context).appName, style: TextStyle(color: colors.text, fontWeight: FontWeight.w700, fontSize: 15)),
                    Text(BrandingScope.of(context).tagline, style: TextStyle(color: colors.secondary, fontSize: 12)),
                  ],
                ),
              ),
              const JoinUsAction(),
              Badge(
                isLabelVisible: _unread > 0,
                label: Text("$_unread"),
                child: const AlertsAction(),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text("My Profile", style: TextStyle(color: colors.text, fontSize: 24, fontWeight: FontWeight.w700)),
          Text("Manage your account, verification and preferences", style: TextStyle(color: colors.secondary, fontSize: 13)),
          const SizedBox(height: 12),
          _summary(colors),
          const SizedBox(height: 12),
          _tabs(colors),
        ],
      ),
    );
  }

  Widget _summary(AppColors colors) {
    final stateName = _stateName ?? _placeName(_states, _stateCode);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          Stack(
            children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: colors.elevated,
                backgroundImage: _photoImage(),
                child: _photoImage() == null ? Text(_initials(), style: TextStyle(color: colors.accent, fontWeight: FontWeight.w700)) : null,
              ),
              Positioned(
                right: 0,
                bottom: 0,
                child: Material(
                  color: colors.accent,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: _editPhoto,
                    child: const SizedBox(
                      width: 28,
                      height: 28,
                      child: Icon(Icons.photo_camera_outlined, size: 16, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_name.isEmpty ? "Member" : _name, style: TextStyle(color: colors.text, fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(
                  stateName == null ? "India" : "$stateName · India",
                  style: TextStyle(color: colors.secondary, fontSize: 12),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: _verificationColor(colors).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(_verificationLabel(_verification), style: TextStyle(color: _verificationColor(colors), fontSize: 12, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => context.push("/verification"),
            child: const Text("Verify"),
          ),
        ],
      ),
    );
  }

  Widget _tabs(AppColors colors) {
    const labels = ["Profile", "Election", "Privacy", "Account"];
    const icons = [Icons.person_outline, Icons.how_to_vote_outlined, Icons.shield_outlined, Icons.settings_outlined];
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(14), border: Border.all(color: colors.border)),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => _selectTab(i),
                child: Container(
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _tab == i ? colors.saffron.withValues(alpha: 0.18) : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icons[i], size: 16, color: _tab == i ? colors.saffron : colors.muted),
                      Text(labels[i], style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: _tab == i ? colors.accent : colors.muted)),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _profileTab(AppColors colors) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        _section(
          colors,
          title: "Personal details",
          icon: Icons.badge_outlined,
          onEdit: _editPersonal,
          child: Column(
            children: [
              _row(colors, "Display name", _name.isEmpty ? "—" : _name),
              _row(colors, "City", _city.isEmpty ? "—" : _city),
              _row(colors, "Language", _languageOptions[_language] ?? _language),
              _row(colors, "Bio", _bio.isEmpty ? "—" : _bio),
            ],
          ),
        ),
        _section(
          colors,
          title: "Professional",
          icon: Icons.work_outline,
          onEdit: _editProfessional,
          child: Column(
            children: [
              _row(colors, "Experience", _experienceOptions[_experience] ?? _experience),
              _row(colors, "Industry", _industryOptions[_industry] ?? _industry),
              _row(colors, "Verification", _verificationLabel(_verification)),
            ],
          ),
        ),
        if (_verification != "verified")
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _section(
              colors,
              title: "Employment verification",
              icon: Icons.verified_outlined,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "A work-email check or a staff review shows that you asked us to confirm employment. It does not publish your employer.",
                    style: TextStyle(color: colors.secondary, fontSize: 13, height: 1.4),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: () => context.push("/verification"), child: const Text("Verify employment")),
                ],
              ),
            ),
          ),
        _section(
          colors,
          title: "Location",
          icon: Icons.place_outlined,
          onEdit: _editLocation,
          child: Column(
            children: [
              _row(colors, "State", _stateName ?? _placeName(_states, _stateCode) ?? "—"),
              _row(colors, "District", _districtName ?? _placeName(_districts, _districtCode) ?? "—"),
              _row(colors, "Sub-district", _subDistrictName ?? _placeName(_subDistricts, _subDistrictCode) ?? "—"),
              _row(colors, "Village", _villageName ?? "—"),
            ],
          ),
        ),
        _section(
          colors,
          title: "My activity",
          icon: Icons.insights_outlined,
          child: Column(
            children: [
              _row(colors, "Discussions", "${_activity["discussions"] ?? 0}"),
              _row(colors, "Comments", "${_activity["comments"] ?? 0}"),
              _row(colors, "Polls", "${_activity["pollsParticipated"] ?? 0}"),
              _row(colors, "Saved posts", "${_activity["savedPosts"] ?? 0}"),
              _row(colors, "Followers", "${_activity["followers"] ?? 0}"),
              _row(colors, "Following", "${_activity["following"] ?? 0}"),
            ],
          ),
        ),
      ],
    );
  }

  Widget _electionTab(AppColors colors) {
    if (_electionLoading) return const Center(child: CircularProgressIndicator());
    if (_villageCode == null) {
      return _empty(colors, "Choose a village on the Profile tab to look up the stored assembly result.");
    }
    if (!_electionMatched) {
      return _empty(colors, _electionMessage ?? "No stored election result for this village.");
    }
    final ranked = [..._nominees]..sort((a, b) => (b.votes ?? -1).compareTo(a.votes ?? -1));
    final total = ranked.fold<num>(0, (sum, person) => sum + (person.votes ?? 0));
    final hasVotes = ranked.isNotEmpty && ranked.every((person) => person.votes != null) && total > 0;
    final winnerVotes = ranked.isEmpty ? null : ranked.first.votes;
    final runner = ranked.length > 1 ? ranked[1] : null;
    final margin = winnerVotes != null && runner?.votes != null ? winnerVotes - runner!.votes! : null;
    final top = ranked.take(4).toList();
    final maxVotes = top.fold<num>(0, (max, person) => (person.votes ?? 0) > max ? person.votes! : max);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        _section(
          colors,
          title: "Constituency",
          icon: Icons.account_balance_outlined,
          child: Column(
            children: [
              _row(colors, "State", _stateName ?? _placeName(_states, _stateCode) ?? "—"),
              _row(colors, "Assembly", _constituency ?? "Not available"),
              _row(colors, "Number", _constituencyNumber?.toString() ?? "Not available"),
              _row(colors, "Election", [_electionName, _electionYear?.toString()].whereType<String>().where((part) => part.isNotEmpty).join(", ")),
            ],
          ),
        ),
        _section(
          colors,
          title: "Latest stored result",
          icon: Icons.emoji_events_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "This is the latest result stored for the matched constituency. It is not labelled as the current officeholder.",
                style: TextStyle(color: colors.secondary, fontSize: 12, height: 1.4),
              ),
              const SizedBox(height: 8),
              _row(colors, "Winner", _winner ?? "Not available"),
              _row(colors, "Party", _winnerParty == null || _winnerParty!.isEmpty ? "Not available" : _winnerParty!),
              _row(colors, "Votes", winnerVotes?.toString() ?? "Not available"),
              _row(colors, "Vote share", hasVotes && winnerVotes != null ? "${(winnerVotes / total * 100).toStringAsFixed(1)}%" : "Not available"),
              _row(colors, "Margin", margin?.toString() ?? "Not available"),
              _row(colors, "Runner-up", runner == null ? "Not available" : runner.name),
            ],
          ),
        ),
        if (top.isNotEmpty)
          _section(
            colors,
            title: "Candidates",
            icon: Icons.bar_chart,
            child: Column(
              children: [
                for (var i = 0; i < top.length; i++) _candidateBar(colors, i + 1, top[i], maxVotes, hasVotes ? total : null),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(onPressed: () => _showAllCandidates(colors, ranked, hasVotes ? total : null), child: Text("View all (${ranked.length})")),
                ),
              ],
            ),
          ),
        ..._civicSections(colors),
      ],
    );
  }

  List<Widget> _civicSections(AppColors colors) {
    final parliament = _civic["parliament"] as Map<String, dynamic>?;
    final schemes = (_civic["schemes"] as List? ?? []).whereType<Map>().toList();
    final manifestos = (_civic["manifestos"] as List? ?? []).whereType<Map>().toList();
    final promises = _civic["promises"] as Map<String, dynamic>?;
    final polls = (_civic["polls"] as List? ?? []).whereType<Map>().toList();
    return [
      if (parliament != null)
        _section(
          colors,
          title: "Parliamentary constituency",
          icon: Icons.account_balance,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(parliament["note"] as String? ?? "", style: TextStyle(color: colors.secondary, fontSize: 12, height: 1.4)),
              _row(colors, "Constituency", "${parliament["constituency"] ?? "Not available"}"),
              _row(colors, "Number", "${parliament["number"] ?? "Not available"}"),
              _row(colors, "Stored winner", "${parliament["winner"] ?? "Not available"}"),
              _row(colors, "Party", "${parliament["party"] ?? "Not available"}"),
              _row(colors, "Margin", "${parliament["margin"] ?? "Not available"}"),
            ],
          ),
        ),
      if (schemes.isNotEmpty)
        _section(
          colors,
          title: "Government schemes",
          icon: Icons.account_balance_wallet_outlined,
          child: Column(
            children: [
              for (final scheme in schemes.take(5))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(scheme["name"] as String? ?? "Scheme", style: TextStyle(color: colors.text, fontSize: 14)),
                  subtitle: Text(scheme["level"] as String? ?? "", style: TextStyle(color: colors.secondary, fontSize: 12)),
                ),
            ],
          ),
        ),
      if (manifestos.isNotEmpty)
        _section(
          colors,
          title: "Published manifestos",
          icon: Icons.menu_book_outlined,
          child: Column(
            children: [
              for (final item in manifestos)
                _row(colors, item["party"] as String? ?? "Party", item["title"] as String? ?? "Manifesto"),
            ],
          ),
        ),
      if (promises != null)
        _section(
          colors,
          title: "Published promise statuses",
          icon: Icons.fact_check_outlined,
          child: Column(children: [for (final entry in promises.entries) _row(colors, entry.key, "${entry.value}")]),
        ),
      if (polls.isNotEmpty)
        _section(
          colors,
          title: "Community polls",
          icon: Icons.poll_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text("These are platform polls, not a population survey.", style: TextStyle(color: colors.secondary, fontSize: 12)),
              for (final poll in polls) _row(colors, poll["status"] as String? ?? "", poll["title"] as String? ?? ""),
            ],
          ),
        ),
    ];
  }

  Widget _candidateBar(AppColors colors, int rank, _Nominee person, num maxVotes, num? total) {
    final share = total != null && person.votes != null ? person.votes! / total : null;
    final widthFactor = maxVotes <= 0 || person.votes == null ? 0.0 : (person.votes! / maxVotes).clamp(0, 1).toDouble();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("$rank  ${person.name}${person.party.isEmpty ? "" : " · ${person.party}"}", style: TextStyle(color: colors.text, fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: widthFactor,
              minHeight: 8,
              backgroundColor: colors.border,
              color: rank == 1 ? colors.success : colors.info,
            ),
          ),
          Text(
            "${person.votes?.toString() ?? "Votes not available"}${share == null ? "" : " · ${(share * 100).toStringAsFixed(1)}%"}",
            style: TextStyle(color: colors.secondary, fontSize: 12),
          ),
        ],
      ),
    );
  }

  void _showAllCandidates(AppColors colors, List<_Nominee> ranked, num? total) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: colors.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (context) {
        var query = "";
        return StatefulBuilder(
          builder: (context, setSheet) {
            final visible = ranked.where((person) => query.isEmpty || person.name.toLowerCase().contains(query.toLowerCase()) || person.party.toLowerCase().contains(query.toLowerCase())).toList();
            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.7,
              builder: (context, scroll) {
                return ListView(
                  controller: scroll,
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text("All candidates", style: TextStyle(color: colors.text, fontSize: 18, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    TextField(
                      decoration: const InputDecoration(labelText: "Search", border: OutlineInputBorder()),
                      onChanged: (value) => setSheet(() => query = value),
                    ),
                    const SizedBox(height: 12),
                    for (final person in visible)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(person.name, style: TextStyle(color: colors.text)),
                        subtitle: Text(
                          "${person.party.isEmpty ? "Party not available" : person.party} · ${person.votes?.toString() ?? "Votes not available"}${total != null && person.votes != null ? " · ${(person.votes! / total * 100).toStringAsFixed(1)}%" : ""}",
                          style: TextStyle(color: colors.secondary),
                        ),
                      ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _privacyTab(AppColors colors) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        _section(
          colors,
          title: "What other members see",
          icon: Icons.visibility_outlined,
          child: Text(
            "Choose who can see each part of your profile. Only me hides it from other members. Poll choices are stored separately from who voted. This does not make a vote cryptographically anonymous.",
            style: TextStyle(color: colors.secondary, fontSize: 13, height: 1.45),
          ),
        ),
        _section(
          colors,
          title: "Visibility",
          icon: Icons.tune,
          child: Column(
            children: [
              _visibility(colors, "Profile", "profileVisibility"),
              _visibility(colors, "Photo", "photoVisibility"),
              _visibility(colors, "Professional", "professionalVisibility"),
              _visibility(colors, "Location", "locationVisibility"),
              _visibility(colors, "Activity", "activityVisibility"),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _privacy["showParticipation"] == true,
                title: Text("Show that I took part in polls", style: TextStyle(color: colors.text, fontSize: 14)),
                subtitle: Text("Other members still cannot see which option you chose.", style: TextStyle(color: colors.secondary, fontSize: 12)),
                onChanged: (value) => _savePrivacy({"showParticipation": value}),
              ),
              _row(colors, "Blocked accounts", "$_blocked"),
              _row(colors, "Reports you filed", "$_reports"),
            ],
          ),
        ),
        _section(
          colors,
          title: "Your data",
          icon: Icons.download_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text("Request a copy of the account data stored for you. The export stays on this device.", style: TextStyle(color: colors.secondary, fontSize: 13, height: 1.4)),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _export, child: const Text("Request my data")),
            ],
          ),
        ),
        _section(
          colors,
          title: "Legal",
          icon: Icons.gavel_outlined,
          child: Column(
            children: [
              _link(colors, "Privacy notice", () => context.push("/legal/privacy")),
              _link(colors, "Community guidelines", () => context.push("/guidelines")),
              _link(colors, "Terms", () => context.push("/legal/terms")),
            ],
          ),
        ),
      ],
    );
  }

  Widget _accountTab(AppColors colors) {
    final appearance = AppearanceScope.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        _section(
          colors,
          title: "Account",
          icon: Icons.account_circle_outlined,
          child: Column(
            children: [
              _link(colors, "Bookmarks", () => context.go("/feed?scope=saved")),
              _link(colors, "My posts", () => context.go("/feed?scope=mine")),
              _row(colors, "Joined", _createdAt == null ? "Not available" : _createdAt!.split("T").first),
              _row(colors, "Email", _email == null || _email!.isEmpty ? "Not on file" : _email!),
              _row(colors, "Mobile", _maskPhone(_phone)),
              _link(colors, "Refer / share the app", () => context.push("/referrals")),
            ],
          ),
        ),
        _section(
          colors,
          title: "Sessions",
          icon: Icons.devices_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!_prefsLoaded) Text("Open this tab to load sessions.", style: TextStyle(color: colors.secondary, fontSize: 13)),
              for (final session in _sessions.where((item) => item["revoked"] != true))
                _row(colors, session["current"] == true ? "This device" : (session["clientLabel"] as String? ?? "Session"), "Active"),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: _revokeOthers, child: const Text("Sign out other sessions")),
            ],
          ),
        ),
        _section(
          colors,
          title: "Notifications",
          icon: Icons.notifications_outlined,
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _replies,
                title: Text("Replies", style: TextStyle(color: colors.text, fontSize: 14)),
                onChanged: (value) => setState(() => _replies = value),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _announcements,
                title: Text("Announcements", style: TextStyle(color: colors.text, fontSize: 14)),
                onChanged: (value) => setState(() => _announcements = value),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _polls,
                title: Text("Poll deadlines", style: TextStyle(color: colors.text, fontSize: 14)),
                onChanged: (value) => setState(() => _polls = value),
              ),
              Align(alignment: Alignment.centerLeft, child: FilledButton(onPressed: _savePrefs, child: const Text("Save notification settings"))),
            ],
          ),
        ),
        _section(
          colors,
          title: "Appearance",
          icon: Icons.dark_mode_outlined,
          child: SegmentedButton<ThemeMode>(
            segments: const [
              ButtonSegment(value: ThemeMode.dark, label: Text("Dark")),
              ButtonSegment(value: ThemeMode.light, label: Text("Light")),
              ButtonSegment(value: ThemeMode.system, label: Text("System")),
            ],
            selected: {appearance.mode},
            onSelectionChanged: (value) => appearance.setMode(value.first),
          ),
        ),
        _section(
          colors,
          title: "Support",
          icon: Icons.help_outline,
          child: Column(
            children: [
              _link(colors, "About", () {
                showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text("Employee Voice India"),
                    content: const Text("Version 1.0.0 (1). An independent community for people who work in IT in India. This is not a government service."),
                    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text("Close"))],
                  ),
                );
              }),
              _row(colors, "Version", "1.0.0 (1)"),
            ],
          ),
        ),
        _section(
          colors,
          title: "Account actions",
          icon: Icons.logout,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OutlinedButton(onPressed: () => AppScope.of(context).signOut(), child: const Text("Sign out")),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: _deactivate, child: const Text("Deactivate account")),
              const SizedBox(height: 8),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: colors.error, foregroundColor: Colors.white),
                onPressed: _confirmDelete,
                child: const Text("Delete account"),
              ),
              const SizedBox(height: 8),
              Text(
                "You can also request deletion on the web at /account/delete without opening the app.",
                style: TextStyle(color: colors.secondary, fontSize: 12, height: 1.4),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _section(AppColors colors, {required String title, required IconData icon, required Widget child, VoidCallback? onEdit}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: colors.border)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: colors.saffron),
                const SizedBox(width: 8),
                Expanded(child: Text(title, style: TextStyle(color: colors.text, fontSize: 16, fontWeight: FontWeight.w600))),
                if (onEdit != null) TextButton(onPressed: onEdit, child: const Text("Edit")),
              ],
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }

  Widget _row(AppColors colors, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 110, child: Text(label, style: TextStyle(color: colors.secondary, fontSize: 13))),
          Expanded(child: Text(value.isEmpty ? "—" : value, style: TextStyle(color: colors.text, fontSize: 14, fontWeight: FontWeight.w600))),
        ],
      ),
    );
  }

  Widget _link(AppColors colors, String label, VoidCallback onTap) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label, style: TextStyle(color: colors.text, fontSize: 14)),
      trailing: Icon(Icons.chevron_right, color: colors.muted),
      onTap: onTap,
    );
  }

  Widget _visibility(AppColors colors, String label, String key) {
    final value = _privacy[key] as String? ?? "members";
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(color: colors.text, fontSize: 14))),
          DropdownButton<String>(
            value: value,
            items: const [
              DropdownMenuItem(value: "members", child: Text("Members")),
              DropdownMenuItem(value: "public", child: Text("Public")),
              DropdownMenuItem(value: "only_me", child: Text("Only me")),
            ],
            onChanged: (next) {
              if (next != null) _savePrivacy({key: next});
            },
          ),
        ],
      ),
    );
  }

  Future<void> _savePrivacy(Map<String, dynamic> patch) async {
    final next = {..._privacy, ...patch};
    setState(() => _privacy = next);
    try {
      final state = AppScope.of(context);
      final saved = await state.client.put("/api/v1/me/privacy", {
        "profileVisibility": next["profileVisibility"],
        "photoVisibility": next["photoVisibility"],
        "professionalVisibility": next["professionalVisibility"],
        "locationVisibility": next["locationVisibility"],
        "activityVisibility": next["activityVisibility"],
        "showParticipation": next["showParticipation"] == true,
      }, bearer: state.access);
      if (mounted) setState(() => _privacy = saved);
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  Widget _empty(AppColors colors, String message) {
    return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(message, textAlign: TextAlign.center, style: TextStyle(color: colors.text, fontSize: 15, height: 1.4))));
  }

  ImageProvider? _photoImage() {
    final url = _photoUrl;
    if (url == null || url.isEmpty) return null;
    final absolute = url.startsWith("http") ? url : "${AppScope.of(context).client.baseUrl}$url";
    final separator = absolute.contains("?") ? "&" : "?";
    return NetworkImage("$absolute${separator}v=$_photoVersion");
  }

  Future<void> _editPhoto() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text("Take a selfie"),
                onTap: () => Navigator.pop(context, "camera"),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text("Choose from gallery"),
                onTap: () => Navigator.pop(context, "gallery"),
              ),
              if (_photoUrl != null)
                ListTile(
                  leading: const Icon(Icons.delete_outline),
                  title: const Text("Remove photo"),
                  onTap: () => Navigator.pop(context, "remove"),
                ),
            ],
          ),
        );
      },
    );
    if (choice == null || !mounted) return;
    final state = AppScope.of(context);
    try {
      if (choice == "remove") {
        await state.client.delete("/api/v1/me/photo", bearer: state.access);
        if (mounted) setState(() => _photoUrl = null);
        return;
      }
      String? path;
      if (choice == "camera") {
        path = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const SelfieScreen()));
      } else {
        final file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1024, maxHeight: 1024, imageQuality: 70);
        path = file?.path;
      }
      if (path == null || !mounted) return;
      final bytes = await File(path).readAsBytes();
      final saved = await state.client.post("/api/v1/me/photo", {"data": base64Encode(bytes)}, bearer: state.access);
      if (mounted) {
        setState(() {
          _photoUrl = saved["photoUrl"] as String?;
          _photoVersion += 1;
        });
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Profile photo saved.")));
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  Future<void> _editPersonal() async {
    final name = TextEditingController(text: _name);
    final city = TextEditingController(text: _city);
    final bio = TextEditingController(text: _bio);
    var language = _language;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheet) {
        return Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
          child: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: "Display name", border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(controller: city, decoration: const InputDecoration(labelText: "City (optional)", border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(controller: bio, maxLength: 280, decoration: const InputDecoration(labelText: "Bio (optional)", border: OutlineInputBorder())),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: language,
                decoration: const InputDecoration(labelText: "Language", border: OutlineInputBorder()),
                items: [for (final entry in _languageOptions.entries) DropdownMenuItem(value: entry.key, child: Text(entry.value))],
                onChanged: (value) => setSheet(() => language = value ?? language),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () {
                  final issue = FormRules.displayName(name.text);
                  if (issue != null) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(issue)));
                    return;
                  }
                  Navigator.pop(context, true);
                },
                child: const Text("Save changes"),
              ),
            ],
          ),
          ),
        );
          },
        );
      },
    );
    if (saved == true) {
      _name = name.text.trim();
      _city = city.text.trim();
      _bio = bio.text.trim();
      _language = language;
      try {
        await _saveProfile();
        if (mounted) {
          setState(() {});
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Profile saved.")));
        }
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
    name.dispose();
    city.dispose();
    bio.dispose();
  }

  Future<void> _editProfessional() async {
    var experience = _experience;
    var industry = _industry;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheet) {
            return Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: experience,
                    decoration: const InputDecoration(labelText: "Experience", border: OutlineInputBorder()),
                    items: [for (final entry in _experienceOptions.entries) DropdownMenuItem(value: entry.key, child: Text(entry.value))],
                    onChanged: (value) => setSheet(() => experience = value ?? experience),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: industry,
                    decoration: const InputDecoration(labelText: "Industry", border: OutlineInputBorder()),
                    items: [for (final entry in _industryOptions.entries) DropdownMenuItem(value: entry.key, child: Text(entry.value))],
                    onChanged: (value) => setSheet(() => industry = value ?? industry),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text("Save changes")),
                ],
              ),
            );
          },
        );
      },
    );
    if (saved == true) {
      _experience = experience;
      _industry = industry;
      try {
        await _saveProfile();
        if (mounted) {
          setState(() {});
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Profile saved.")));
        }
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _editLocation() async {
    final app = AppScope.of(context);
    if (_states.isEmpty) {
      final states = await app.client.get("/api/v1/locations/states", bearer: app.access);
      _states = _places(states);
    }
    if (_stateCode != null && _districts.isEmpty) await _loadDistricts(keepChildren: true);
    if (_districtCode != null && _subDistricts.isEmpty) await _loadSubDistricts(keepChildren: true);
    if (_subDistrictCode != null && _villages.isEmpty) await _loadVillages("");
    if (!mounted) return;
    var stateCode = _stateCode;
    var districtCode = _districtCode;
    var subCode = _subDistrictCode;
    var villageCode = _villageCode;
    var villageName = _villageName;
    var districts = List<_PlaceOption>.from(_districts);
    var subs = List<_PlaceOption>.from(_subDistricts);
    var villages = List<_PlaceOption>.from(_villages);
    var villageHint = "No villages are stored for this sub-district yet.";
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheet) {
            Future<void> refreshDistricts() async {
              _stateCode = stateCode;
              await _loadDistricts();
              districts = List.of(_districts);
              subs = [];
              villages = [];
              districtCode = null;
              subCode = null;
              villageCode = null;
              villageName = null;
              setSheet(() {});
            }

            Future<void> refreshSubs() async {
              _districtCode = districtCode;
              await _loadSubDistricts();
              subs = List.of(_subDistricts);
              villages = [];
              subCode = null;
              villageCode = null;
              villageName = null;
              setSheet(() {});
            }

            Future<void> refreshVillages() async {
              _subDistrictCode = subCode;
              try {
                await _loadVillages("");
                villages = List.of(_villages);
                villageHint = villages.isEmpty ? "No villages are stored for this sub-district yet." : "";
              } catch (_) {
                villages = [];
                villageHint = "Villages did not load. Try again.";
              }
              setSheet(() {});
            }

            Widget menu(String label, int? value, List<_PlaceOption> options, ValueChanged<int?> onChanged, {String? emptyHint}) {
              final selected = options.any((option) => option.code == value) ? value : null;
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DropdownButtonFormField<int>(
                      key: ValueKey("$label-$selected-${options.length}"),
                      initialValue: selected,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
                      items: [for (final option in options) DropdownMenuItem(value: option.code, child: Text(option.name))],
                      onChanged: options.isEmpty ? null : onChanged,
                    ),
                    if (options.isEmpty && emptyHint != null)
                      Padding(padding: const EdgeInsets.only(top: 4), child: Text(emptyHint, style: const TextStyle(fontSize: 12))),
                  ],
                ),
              );
            }

            return Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    menu("State", stateCode, _states, (value) async {
                      stateCode = value;
                      await refreshDistricts();
                    }),
                    menu("District", districtCode, districts, (value) async {
                      districtCode = value;
                      await refreshSubs();
                    }),
                    menu("Sub-district", subCode, subs, (value) async {
                      subCode = value;
                      villageCode = null;
                      villageName = null;
                      await refreshVillages();
                    }, emptyHint: districtCode == null ? null : "No sub-districts are stored for this district yet."),
                    menu("Village", villageCode, villages, (value) {
                      final match = villages.where((item) => item.code == value);
                      setSheet(() {
                        villageCode = value;
                        villageName = match.isEmpty ? null : match.first.name;
                      });
                    }, emptyHint: subCode == null ? null : villageHint),
                    FilledButton(
                      onPressed: () {
                        final missing = <String>[
                          if (stateCode == null) "Choose a state.",
                          if (districtCode == null) "Choose a district.",
                          if (subCode == null) "Choose a sub-district.",
                          if (villageCode == null) "Choose a village.",
                        ];
                        if (missing.isNotEmpty && missing.length < 4) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(missing.join("\n"))));
                          return;
                        }
                        Navigator.pop(context, true);
                      },
                      child: const Text("Save changes"),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    if (saved == true) {
      _stateCode = stateCode;
      _districtCode = districtCode;
      _subDistrictCode = subCode;
      _villageCode = villageCode;
      _villageName = villageName;
      _districts = districts;
      _subDistricts = subs;
      _villages = villages;
      try {
        await _saveProfile();
        if (mounted) {
          setState(() {});
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Location saved.")));
        }
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } else {
      await _load();
    }
  }

  Future<void> _export() async {
    final state = AppScope.of(context);
    try {
      final export = await state.client.get("/api/v1/me/export", bearer: state.access);
      final posts = (export["posts"] as List?)?.length ?? 0;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Your data export is ready. It includes $posts posts. The file stays on this device.")));
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  Future<void> _revokeOthers() async {
    final state = AppScope.of(context);
    try {
      await state.client.post("/api/v1/me/sessions/revoke-others", null, bearer: state.access);
      _prefsLoaded = false;
      await _ensurePrefs();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Other sessions were signed out.")));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  Future<void> _deactivate() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Deactivate account"),
        content: const Text("You will be signed out. A later sign-in can reactivate the account."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text("Cancel")),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text("Deactivate")),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final state = AppScope.of(context);
    await state.client.post("/api/v1/me/deactivate", null, bearer: state.access);
    await state.signOut();
  }

  Future<void> _confirmDelete() async {
    final phrase = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete account"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text("Deletion removes your ability to sign in. Type delete my account to confirm. You can also request deletion on the web at /account/delete."),
            const SizedBox(height: 12),
            TextField(controller: phrase, decoration: const InputDecoration(labelText: "Type delete my account", border: OutlineInputBorder())),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text("Cancel")),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text("Delete account")),
        ],
      ),
    );
    final text = phrase.text.trim().toLowerCase();
    phrase.dispose();
    if (confirmed != true || !mounted) return;
    if (text != "delete my account") {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Type delete my account to confirm.")));
      return;
    }
    final state = AppScope.of(context);
    try {
      await state.client.post("/api/v1/me/privacy-requests", {"type": "deletion", "phrase": "delete my account"}, bearer: state.access);
      await state.signOut();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }
}
