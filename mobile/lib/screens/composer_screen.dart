import "dart:convert";

import "package:flutter/material.dart";
import "package:image_picker/image_picker.dart";
import "package:flutter_secure_storage/flutter_secure_storage.dart";
import "package:go_router/go_router.dart";

import "../core/api_client.dart";
import "../core/app_theme.dart";
import "../core/rules.dart";
import "../main.dart";
import "feed_screens.dart";

class ComposerScreen extends StatefulWidget {
  const ComposerScreen({super.key, this.startAsPoll = false});
  final bool startAsPoll;

  @override
  State<ComposerScreen> createState() => _ComposerScreenState();
}

class _ComposerScreenState extends State<ComposerScreen> {
  static const _draftKey = "post_drafts";
  final _storage = const FlutterSecureStorage();
  final _title = TextEditingController();
  final _body = TextEditingController();
  String? _category;
  bool _anonymous = false;
  bool _poll = false;
  bool _followersOnly = false;
  bool _repliesOpen = true;
  String? _warning;
  String? _imageData;
  String? _linkUrl;
  String? _linkTitle;
  int? _stateCode;
  String _kind = "post";
  DateTime? _scheduledAt;
  List<Map<String, dynamic>> _mentionHits = [];
  final _optionA = TextEditingController();
  final _optionB = TextEditingController();
  String? _name;
  String? _photoUrl;
  bool _busy = false;
  bool _dirty = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _poll = widget.startAsPoll;
    _title.addListener(_markDirty);
    _body.addListener(_markDirty);
    _body.addListener(() => _searchMentions(_body.text));
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadProfile());
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _optionA.dispose();
    _optionB.dispose();
    super.dispose();
  }

  void _markDirty() {
    final dirty = _title.text.trim().isNotEmpty || _body.text.trim().isNotEmpty || _optionA.text.trim().isNotEmpty;
    if (dirty != _dirty && mounted) setState(() => _dirty = dirty);
  }

  Future<void> _loadProfile() async {
    final state = AppScope.of(context);
    try {
      final me = await state.client.get("/api/v1/me", bearer: state.access);
      final profile = me["profile"] as Map<String, dynamic>? ?? {};
      if (!mounted) return;
      setState(() {
        _name = profile["displayName"] as String?;
        _photoUrl = profile["photoUrl"] as String?;
      });
    } catch (_) {}
  }

  String? _absolute(String? url) {
    if (url == null || url.isEmpty) return null;
    if (url.startsWith("http")) return url;
    return "${AppScope.of(context).client.baseUrl}$url";
  }

  bool get _canPost {
    if (_busy) return false;
    if (_poll) {
      return _body.text.trim().length >= 8 && _optionA.text.trim().isNotEmpty && _optionB.text.trim().isNotEmpty && FormRules.postBody(_body.text) == null;
    }
    if (_category == null) return false;
    return FormRules.postTitle(_title.text) == null && FormRules.postBody(_body.text) == null;
  }

  Future<void> _publish() async {
    final titleError = FormRules.postTitle(_title.text);
    final bodyError = FormRules.postBody(_body.text);
    setState(() => _error = _poll ? bodyError : _category == null ? "Choose a topic." : titleError ?? bodyError);
    if (!_canPost) return;
    final state = AppScope.of(context);
    setState(() => _busy = true);
    try {
      if (_poll) {
        await state.client.post(
          "/api/v1/polls",
          {"question": _body.text.trim(), "options": [_optionA.text.trim(), _optionB.text.trim()], "days": 3},
          bearer: state.access,
        );
        if (mounted) context.go("/polls");
        return;
      }
      await state.client.post(
        "/api/v1/posts",
        {
          "title": _title.text.trim(),
          "body": _body.text.trim(),
          "category": _category,
          "anonymous": _anonymous,
          "audience": _followersOnly ? "followers" : "members",
          "commentsEnabled": _repliesOpen,
          "contentWarning": _warning,
          "stateLgdCode": _stateCode,
          "imageData": _imageData,
          "linkUrl": _linkUrl,
          "kind": _kind,
          "scheduledAt": _scheduledAt?.toUtc().toIso8601String(),
        },
        bearer: state.access,
      );
      if (mounted) context.pop();
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<List<Map<String, dynamic>>> _readDrafts() async {
    final raw = await _storage.read(key: _draftKey);
    if (raw == null || raw.isEmpty) return [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return [];
    return decoded.whereType<Map>().map((item) => item.cast<String, dynamic>()).toList();
  }

  Future<void> _saveDraft() async {
    if (_body.text.trim().isEmpty && _title.text.trim().isEmpty) return;
    final drafts = await _readDrafts();
    drafts.insert(0, {
      "title": _title.text.trim(),
      "body": _body.text.trim(),
      "category": _category,
      "savedAt": DateTime.now().toIso8601String(),
    });
    await _storage.write(key: _draftKey, value: jsonEncode(drafts.take(20).toList()));
    if (mounted) {
      setState(() => _dirty = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Draft saved on this phone")));
    }
    if (!mounted) return;
    final client = AppScope.of(context).client;
    final access = AppScope.of(context).access;
    try {
      await client.post(
        "/api/v1/me/drafts",
        {"title": _title.text.trim(), "body": _body.text.trim(), "category": _category, "anonymous": _anonymous},
        bearer: access,
      );
    } catch (_) {}
  }

  Future<void> _pickImage(ImageSource source) async {
    final file = await ImagePicker().pickImage(source: source, maxWidth: 1600, imageQuality: 80);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (bytes.length > 1500000) {
      if (mounted) setState(() => _error = "Choose an image under 1.5 MB.");
      return;
    }
    setState(() => _imageData = base64Encode(bytes));
  }

  Future<void> _addLink() async {
    final controller = TextEditingController(text: _linkUrl);
    final url = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Article link"),
        content: TextField(controller: controller, decoration: const InputDecoration(hintText: "https://")),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text("Cancel")),
          TextButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text("Add")),
        ],
      ),
    );
    if (url == null || url.isEmpty || !mounted) return;
    try {
      final preview = await AppScope.of(context).client.post("/api/v1/links/preview", {"url": url}, bearer: AppScope.of(context).access);
      setState(() {
        _linkUrl = preview["url"] as String? ?? url;
        _linkTitle = preview["title"] as String?;
        _kind = "news";
      });
    } on ApiException catch (error) {
      setState(() => _error = error.message);
    }
  }

  Future<void> _searchMentions(String value) async {
    final match = RegExp(r"@([A-Za-z]{2,})$").firstMatch(value);
    if (match == null) {
      if (_mentionHits.isNotEmpty) setState(() => _mentionHits = []);
      return;
    }
    try {
      final result = await AppScope.of(context).client.get("/api/v1/members/search?q=${Uri.encodeQueryComponent(match.group(1)!)}", bearer: AppScope.of(context).access);
      if (!mounted) return;
      setState(() => _mentionHits = (result["items"] as List? ?? []).cast<Map<String, dynamic>>());
    } catch (_) {}
  }

  void _preview() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_anonymous ? "Anonymous employee" : (_name ?? "Member"), style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(_title.text.trim().isEmpty ? _body.text.trim().split("\n").first : _title.text.trim(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(_body.text.trim()),
            if (_linkTitle != null) Text(_linkTitle!, style: const TextStyle(fontSize: 13)),
          ],
        ),
      ),
    );
  }

  Future<void> _openDrafts() async {
    final drafts = await _readDrafts();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        if (drafts.isEmpty) {
          return const Padding(padding: EdgeInsets.all(24), child: Text("No drafts on this phone."));
        }
        return ListView(
          children: [
            for (var index = 0; index < drafts.length; index++)
              ListTile(
                title: Text((drafts[index]["title"] as String?)?.isNotEmpty == true ? drafts[index]["title"] as String : "Untitled draft"),
                subtitle: Text((drafts[index]["body"] as String? ?? "").split("\n").first, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () {
                  setState(() {
                    _title.text = drafts[index]["title"] as String? ?? "";
                    _body.text = drafts[index]["body"] as String? ?? "";
                    _category = drafts[index]["category"] as String?;
                    _error = null;
                  });
                  Navigator.pop(context);
                },
              ),
          ],
        );
      },
    );
  }

  Future<void> _close() async {
    if (!_dirty) {
      context.pop();
      return;
    }
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: const Text("Save draft"), onTap: () => Navigator.pop(context, "save")),
            ListTile(title: const Text("Discard"), onTap: () => Navigator.pop(context, "discard")),
            ListTile(title: const Text("Continue editing"), onTap: () => Navigator.pop(context, "stay")),
          ],
        ),
      ),
    );
    if (!mounted || choice == null || choice == "stay") return;
    if (choice == "save") await _saveDraft();
    if (mounted) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final light = Theme.of(context).brightness == Brightness.light;
    final photo = _absolute(_photoUrl);
    final count = _body.text.characters.length;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
        backgroundColor: light ? Colors.white : colors.background,
        body: SafeArea(
          child: Column(
            children: [
              SizedBox(
                height: 58,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: [
                      IconButton(tooltip: "Close", onPressed: _close, icon: Icon(Icons.close, color: colors.text)),
                      Expanded(child: Text("Create post", style: TextStyle(color: colors.text, fontSize: 18, fontWeight: FontWeight.w600))),
                      TextButton(onPressed: _openDrafts, child: const Text("Drafts")),
                      FilledButton(
                        onPressed: _canPost ? _publish : null,
                        style: FilledButton.styleFrom(minimumSize: const Size(72, 36), padding: const EdgeInsets.symmetric(horizontal: 16)),
                        child: _busy
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Text("Post"),
                      ),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: colors.border),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 22,
                          backgroundColor: colors.elevated,
                          backgroundImage: photo == null ? null : NetworkImage(photo),
                          child: photo == null ? Icon(Icons.person_outline, color: colors.accent) : null,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_name ?? "Member", style: TextStyle(color: colors.text, fontSize: 15, fontWeight: FontWeight.w600)),
                              Text("Visible to signed-in members", style: TextStyle(color: colors.secondary, fontSize: 12)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text("Post")),
                        ButtonSegment(value: true, label: Text("Poll")),
                      ],
                      selected: {_poll},
                      onSelectionChanged: (value) => setState(() => _poll = value.first),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text("Post anonymously"),
                      subtitle: const Text("Members see “Anonymous employee”. Staff can still see the account for abuse reports and legal requests."),
                      value: _anonymous,
                      onChanged: _poll ? null : (value) => setState(() => _anonymous = value),
                    ),
                    if (!_poll) ...[
                    Text("Topic", style: TextStyle(color: colors.secondary, fontSize: 12, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final topic in postCategories)
                          ChoiceChip(
                            label: Text(topic.$2),
                            selected: _category == topic.$1,
                            onSelected: (_) => setState(() => _category = topic.$1),
                          ),
                      ],
                    ),
                    ],
                    const SizedBox(height: 8),
                    TextField(
                      controller: _title,
                      textCapitalization: TextCapitalization.sentences,
                      style: TextStyle(color: colors.text, fontSize: 18, fontWeight: FontWeight.w600),
                      decoration: InputDecoration(hintText: "Title (optional)", border: InputBorder.none, hintStyle: TextStyle(color: colors.muted, fontWeight: FontWeight.w500)),
                    ),
                    if (_poll) ...[
                      TextField(controller: _optionA, decoration: const InputDecoration(hintText: "Option 1", border: InputBorder.none)),
                      TextField(controller: _optionB, decoration: const InputDecoration(hintText: "Option 2", border: InputBorder.none)),
                      Text("The poll stays open for 3 days. Counts stay hidden until it closes and at least 5 people have voted.", style: TextStyle(color: colors.secondary, fontSize: 12, height: 1.4)),
                    ],
                    TextField(
                      controller: _body,
                      minLines: 8,
                      maxLines: null,
                      textCapitalization: TextCapitalization.sentences,
                      style: TextStyle(color: colors.text, fontSize: 16, height: 1.45),
                      decoration: InputDecoration(
                        hintText: "What's on your mind?",
                        border: InputBorder.none,
                        hintStyle: TextStyle(color: colors.muted, fontWeight: FontWeight.w400),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text("$count/5000", style: TextStyle(color: count > 5000 ? colors.error : colors.muted, fontSize: 12)),
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final tag in const ["#Salary", "#EmployeeRights", "#IncomeTax", "#EPFO"])
                          ActionChip(label: Text(tag), onPressed: () => _body.text = "${_body.text.trim()} $tag"),
                      ],
                    ),
                    for (final person in _mentionHits)
                      ListTile(
                        dense: true,
                        title: Text(person["displayName"] as String? ?? ""),
                        onTap: () {
                          _body.text = _body.text.replaceFirst(RegExp(r"@[A-Za-z]*$"), "@${person["displayName"]} ");
                          setState(() => _mentionHits = []);
                        },
                      ),
                    if (_imageData != null) const Text("Image attached"),
                    if (_linkTitle != null) Text(_linkTitle!, style: TextStyle(color: colors.info)),
                    if (_warning != null) Text("Warning: $_warning", style: TextStyle(color: colors.secondary, fontSize: 12)),
                    Wrap(
                      children: [
                        IconButton(tooltip: "Photo", onPressed: () => _pickImage(ImageSource.gallery), icon: const Icon(Icons.image_outlined)),
                        IconButton(tooltip: "Camera", onPressed: () => _pickImage(ImageSource.camera), icon: const Icon(Icons.photo_camera_outlined)),
                        IconButton(tooltip: "Link", onPressed: _addLink, icon: const Icon(Icons.link)),
                        IconButton(tooltip: "Preview", onPressed: _preview, icon: const Icon(Icons.visibility_outlined)),
                        IconButton(
                          tooltip: "More",
                          onPressed: () async {
                            final host = context;
                            final choice = await showModalBottomSheet<String>(
                              context: host,
                              showDragHandle: true,
                              builder: (sheetContext) => Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ListTile(title: const Text("Question"), onTap: () => Navigator.pop(sheetContext, "question")),
                                  ListTile(title: const Text("Discussion"), onTap: () => Navigator.pop(sheetContext, "discussion")),
                                  ListTile(title: const Text("Followers only"), onTap: () => Navigator.pop(sheetContext, "followers")),
                                  ListTile(title: const Text("Turn replies off"), onTap: () => Navigator.pop(sheetContext, "replies")),
                                  ListTile(title: const Text("Sensitive workplace experience"), onTap: () => Navigator.pop(sheetContext, "warning")),
                                  ListTile(title: const Text("Publish in one hour"), onTap: () => Navigator.pop(sheetContext, "schedule")),
                                  ListTile(title: const Text("Tag a state"), onTap: () => Navigator.pop(sheetContext, "state")),
                                ],
                              ),
                            );
                            if (!host.mounted || choice == null) return;
                            if (choice == "state") {
                              final scope = AppScope.of(host);
                              final states = await scope.client.get("/api/v1/locations/states", bearer: scope.access);
                              if (!host.mounted) return;
                              final rows = states["items"] as List? ?? (states.values.length == 1 ? const [] : []);
                              final list = states.containsKey("items") ? rows : <dynamic>[];
                              final picked = await showModalBottomSheet<int>(
                                context: host,
                                showDragHandle: true,
                                builder: (sheetContext) => ListView(
                                  children: [
                                    for (final item in list)
                                      if (item is Map)
                                        ListTile(title: Text("${item["nameEn"] ?? ""}"), onTap: () => Navigator.pop(sheetContext, item["lgdCode"] as int?)),
                                  ],
                                ),
                              );
                              if (!host.mounted || picked == null) return;
                              setState(() => _stateCode = picked);
                              return;
                            }
                            setState(() {
                              if (choice == "question" || choice == "discussion") _kind = choice;
                              if (choice == "followers") _followersOnly = true;
                              if (choice == "replies") _repliesOpen = false;
                              if (choice == "warning") _warning = "Sensitive workplace experience";
                              if (choice == "schedule") _scheduledAt = DateTime.now().add(const Duration(hours: 1));
                            });
                          },
                          icon: const Icon(Icons.add_circle_outline),
                        ),
                      ],
                    ),
                    if (_error != null) Text(_error!, style: TextStyle(color: colors.error, fontSize: 13)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
