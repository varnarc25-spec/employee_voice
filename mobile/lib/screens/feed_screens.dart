import "package:flutter/material.dart";
import "package:go_router/go_router.dart";
import "package:share_plus/share_plus.dart";
import "package:url_launcher/url_launcher.dart";

import "../core/api_client.dart";
import "../core/app_theme.dart";
import "../core/rules.dart";
import "../core/widgets.dart";
import "../main.dart";

Future<void> _openExternal(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null || (uri.scheme != "https" && uri.scheme != "http")) return;
  await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
}

const postCategories = <(String, String)>[
  ("salary", "Salary"),
  ("layoffs", "Layoffs"),
  ("workingHours", "Working hours"),
  ("careerGrowth", "Career growth"),
  ("workplaceTreatment", "Workplace treatment"),
  ("benefits", "Benefits"),
  ("employeeRights", "Employee rights"),
];

class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key, this.initialScope});
  final String? initialScope;

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  static const _tabs = ["forYou", "following", "myState"];
  String? _category;
  int _tab = 0;
  String? _library;
  bool _showBrand = true;
  final _pages = PageController();
  final _cache = <String, List<Map<String, dynamic>>>{};
  final _errors = <String, String?>{};
  final _loading = <String>{};
  int _unread = 0;
  bool _headerFailed = false;
  Set<String> _followedTopics = {};

  @override
  void initState() {
    super.initState();
    final requested = widget.initialScope;
    if (requested == "saved" || requested == "mine") _library = requested;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadHeader();
      _ensure(_library ?? _tabs[_tab], force: true);
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  String _cacheKey(String scope) => "$scope|${_category ?? ""}";

  Future<void> _loadHeader() async {
    final state = AppScope.of(context);
    try {
      final results = await Future.wait([
        state.client.get("/api/v1/notifications", bearer: state.access),
        state.client.get("/api/v1/me/topics", bearer: state.access),
      ]);
      if (!mounted) return;
      setState(() {
        _unread = (results[0]["items"] as List? ?? []).where((item) => item is Map && item["isRead"] != true).length;
        _followedTopics = (results[1]["items"] as List? ?? []).map((item) => "$item").toSet();
        _headerFailed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _headerFailed = true);
    }
  }

  Future<void> _ensure(String scope, {bool force = false}) async {
    final key = _cacheKey(scope);
    if (!force && _cache.containsKey(key)) return;
    final state = AppScope.of(context);
    setState(() => _loading.add(key));
    try {
      final query = StringBuffer("/api/v1/posts?scope=$scope");
      if (_category != null) query.write("&category=$_category");
      final body = await state.client.get(query.toString(), bearer: state.access);
      if (!mounted) return;
      setState(() {
        _cache[key] = (body["items"] as List? ?? []).cast<Map<String, dynamic>>();
        _errors[key] = null;
      });
    } catch (error) {
      if (mounted) setState(() => _errors[key] = error.toString());
    } finally {
      if (mounted) setState(() => _loading.remove(key));
    }
  }

  void _selectTab(int index) {
    if (_library != null) setState(() => _library = null);
    if (_tab == index) return;
    setState(() => _tab = index);
    _pages.animateToPage(index, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    _ensure(_tabs[index]);
  }

  Future<void> _toggleTopic() async {
    final category = _category;
    if (category == null) return;
    final state = AppScope.of(context);
    final following = _followedTopics.contains(category);
    setState(() {
      if (following) {
        _followedTopics.remove(category);
      } else {
        _followedTopics.add(category);
      }
    });
    try {
      if (following) {
        await state.client.delete("/api/v1/me/topics/$category", bearer: state.access);
      } else {
        await state.client.put("/api/v1/me/topics/$category", null, bearer: state.access);
      }
    } catch (error) {
      setState(() {
        if (following) {
          _followedTopics.add(category);
        } else {
          _followedTopics.remove(category);
        }
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  void _selectCategory(String? value) {
    if (_category == value) return;
    setState(() {
      _category = value;
      _cache.clear();
    });
    _ensure(_library ?? _tabs[_tab], force: true);
  }

  String? _absolute(String? url) {
    if (url == null || url.isEmpty) return null;
    if (url.startsWith("http")) return url;
    return "${AppScope.of(context).client.baseUrl}$url";
  }

  String _when(dynamic value) {
    final parsed = DateTime.tryParse("$value");
    if (parsed == null) return "";
    final delta = DateTime.now().difference(parsed.toLocal());
    if (delta.inMinutes < 1) return "now";
    if (delta.inHours < 1) return "${delta.inMinutes}m";
    if (delta.inDays < 1) return "${delta.inHours}h";
    if (delta.inDays < 7) return "${delta.inDays}d";
    return "${parsed.day}/${parsed.month}";
  }

  String _count(dynamic value) {
    final count = value is num ? value.toInt() : int.tryParse("$value") ?? 0;
    if (count <= 0) return "";
    if (count < 1000) return "$count";
    if (count < 1000000) return "${(count / 1000).toStringAsFixed(count < 10000 ? 1 : 0)}K";
    return "${(count / 1000000).toStringAsFixed(1)}M";
  }

  Future<void> _support(Map<String, dynamic> post) async {
    final state = AppScope.of(context);
    final id = post["id"] as String;
    final supported = post["viewerSupported"] == true;
    final previous = post["supportCount"];
    setState(() {
      post["viewerSupported"] = !supported;
      post["supportCount"] = (previous is num ? previous.toInt() : 0) + (supported ? -1 : 1);
    });
    try {
      if (supported) {
        await state.client.delete("/api/v1/posts/$id/support", bearer: state.access);
      } else {
        await state.client.post("/api/v1/posts/$id/support", null, bearer: state.access);
      }
    } catch (error) {
      setState(() {
        post["viewerSupported"] = supported;
        post["supportCount"] = previous;
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  Future<void> _savePost(Map<String, dynamic> post) async {
    final state = AppScope.of(context);
    final id = post["id"] as String;
    final saved = post["viewerSaved"] == true;
    setState(() => post["viewerSaved"] = !saved);
    try {
      if (saved) {
        await state.client.delete("/api/v1/posts/$id/save", bearer: state.access);
      } else {
        await state.client.post("/api/v1/posts/$id/save", null, bearer: state.access);
      }
    } catch (error) {
      setState(() => post["viewerSaved"] = saved);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  void _refreshCurrent() => _ensure(_library ?? _tabs[_tab], force: true);

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Scaffold(
      backgroundColor: Theme.of(context).brightness == Brightness.light ? Colors.white : colors.background,
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.push("/compose").then((_) => _refreshCurrent()),
        tooltip: "New post",
        child: const Icon(Icons.edit_outlined),
      ),
      body: NotificationListener<ScrollUpdateNotification>(
        onNotification: (notice) {
          if (notice.metrics.axis != Axis.vertical) return false;
          if (notice.scrollDelta == null) return false;
          if (notice.scrollDelta! > 6 && _showBrand) setState(() => _showBrand = false);
          if (notice.scrollDelta! < -6 && !_showBrand) setState(() => _showBrand = true);
          if (notice.metrics.pixels <= 0 && !_showBrand) setState(() => _showBrand = true);
          return false;
        },
        child: SafeArea(
          child: Column(
            children: [
              AnimatedSize(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                alignment: Alignment.topCenter,
                child: _showBrand ? FeedAppBar(colors: colors, unread: _unread) : const SizedBox(width: double.infinity),
              ),
              if (_headerFailed) _headerRetry(colors),
              if (_library != null) _libraryBanner(colors),
              FeedTimelineTabBar(colors: colors, index: _library == null ? _tab : -1, onSelected: _selectTab),
              FeedTopicFilterBar(colors: colors, categories: postCategories, selected: _category, onSelected: _selectCategory),
              if (_category != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _toggleTopic,
                    child: Text(_followedTopics.contains(_category) ? "Following this topic" : "Follow this topic"),
                  ),
                ),
              Divider(height: 1, color: colors.border),
              Expanded(child: _library == null ? _pagesView(colors) : _list(colors, _library!)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _headerRetry(AppColors colors) {
    return Material(
      color: colors.card,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(child: Text("Alerts didn't load.", style: TextStyle(color: colors.text, fontSize: 13))),
            TextButton(onPressed: _loadHeader, child: const Text("Retry")),
          ],
        ),
      ),
    );
  }

  Widget _libraryBanner(AppColors colors) {
    final label = _library == "saved" ? "Bookmarks" : "My posts";
    return Container(
      width: double.infinity,
      color: colors.card,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(color: colors.text, fontWeight: FontWeight.w700))),
          TextButton(onPressed: () { setState(() => _library = null); _ensure(_tabs[_tab]); }, child: const Text("Home")),
        ],
      ),
    );
  }

  Widget _pagesView(AppColors colors) {
    return PageView(
      controller: _pages,
      onPageChanged: (index) {
        setState(() => _tab = index);
        _ensure(_tabs[index]);
      },
      children: [for (final scope in _tabs) _list(colors, scope)],
    );
  }

  Widget _list(AppColors colors, String scope) {
    final key = _cacheKey(scope);
    if (!_cache.containsKey(key) && !_loading.contains(key)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ensure(scope);
      });
    }
    final loading = _loading.contains(key) && !_cache.containsKey(key);
    final error = _errors[key];
    final items = _cache[key] ?? const <Map<String, dynamic>>[];
    final voices = items.where((post) => _newsBody(post["body"] as String? ?? "") == null).toList();
    final news = items.where((post) => _newsBody(post["body"] as String? ?? "") != null).toList();
    final rows = _feedRows(colors, scope, voices, news);
    return StatusBody(
      loading: loading,
      error: error,
      onRetry: () => _ensure(scope, force: true),
      empty: items.isEmpty,
      emptyText: scope == "following" ? "Posts from people you follow will show up here." : scope == "saved" ? "No bookmarks yet." : "No posts in this category yet.",
      child: RefreshIndicator(
        onRefresh: () => _ensure(scope, force: true),
        child: ListView(
          key: PageStorageKey(key),
          children: rows,
        ),
      ),
    );
  }

  List<Widget> _feedRows(AppColors colors, String scope, List<Map<String, dynamic>> voices, List<Map<String, dynamic>> news) {
    final rows = <Widget>[];
    if (scope == "myState") {
      rows.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton(onPressed: () => context.go("/state"), child: const Text("Open civic information")),
        ),
      ));
    }
    if (voices.isEmpty && news.isNotEmpty) {
      rows.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text("Workplace posts from members show up here.", style: TextStyle(color: colors.muted, fontSize: 14, height: 1.4)),
      ));
    }
    if (voices.isNotEmpty) rows.add(_post(colors, voices.first));
    if (news.isNotEmpty) rows.add(_newsStrip(colors, news));
    for (final post in voices.skip(voices.isNotEmpty ? 1 : 0)) {
      rows.add(Divider(height: 1, color: colors.border));
      rows.add(_post(colors, post));
    }
    return rows;
  }

  Widget _avatar(AppColors colors, String? photo, {required bool platform}) {
    if (platform) {
      return ClipOval(child: Image.asset("assets/brand/logo.png", width: 40, height: 40, fit: BoxFit.cover));
    }
    return CircleAvatar(
      radius: 20,
      backgroundColor: colors.elevated,
      backgroundImage: photo == null ? null : NetworkImage(photo),
      child: photo == null ? Icon(Icons.person_outline, size: 20, color: colors.accent) : null,
    );
  }

  Widget _post(AppColors colors, Map<String, dynamic> post) {
    final photo = _absolute(post["authorPhotoUrl"] as String?);
    final name = post["authorDisplayName"] as String? ?? "Member";
    final parsed = _newsBody(post["body"] as String? ?? "");
    final anonymous = post["anonymous"] == true;
    final platform = !anonymous && (name == "Employee Voice India" || parsed != null);
    final liked = post["viewerSupported"] == true;
    final saved = post["viewerSaved"] == true;
    final comments = _count(post["commentCount"]);
    final supports = _count(post["supportCount"]);
    return InkWell(
      onTap: () => context.push("/posts/${post["id"]}").then((_) => _refreshCurrent()),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _avatar(colors, photo, platform: platform),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: colors.text, fontWeight: FontWeight.w600, fontSize: 15)),
                  Text(
                    platform && parsed != null ? "Source: ${parsed.publisher} · ${_when(post["createdAt"])}" : _when(post["createdAt"]),
                    style: TextStyle(color: colors.muted, fontSize: 12),
                  ),
                  const SizedBox(height: 6),
                  Text((parsed?.label ?? _label(post["category"])).toUpperCase(), style: TextStyle(color: colors.secondary, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.4)),
                  const SizedBox(height: 4),
                  Text(post["title"] as String? ?? "", maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: colors.text, fontWeight: FontWeight.w600, fontSize: platform ? 16 : 15, height: 1.35)),
                  if ((parsed?.summary ?? post["body"] as String? ?? "").isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(parsed?.summary ?? post["body"] as String, maxLines: platform ? 4 : 6, overflow: TextOverflow.ellipsis, style: TextStyle(color: colors.text, fontSize: 15, height: 1.45)),
                    ),
                  if ((post["contentWarning"] as String?)?.isNotEmpty == true)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text("Sensitive: ${post["contentWarning"]}", style: TextStyle(color: colors.secondary, fontSize: 12)),
                    ),
                  if ((post["imageUrl"] as String?)?.isNotEmpty == true)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.network(_absolute(post["imageUrl"] as String)!, height: 180, width: double.infinity, fit: BoxFit.cover),
                      ),
                    ),
                  if ((post["linkTitle"] as String?)?.isNotEmpty == true)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text("${post["linkDomain"] ?? ""} · ${post["linkTitle"]}", maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: colors.info, fontSize: 13)),
                    ),
                  if (parsed != null)
                    TextButton(
                      style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 32), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                      onPressed: () => _openExternal(parsed.url),
                      child: Text("Read original article", style: TextStyle(color: colors.info, fontSize: 13)),
                    ),
                  Row(
                    children: [
                      _action(Icons.chat_bubble_outline, comments, colors.muted, () => context.push("/posts/${post["id"]}")),
                      _action(liked ? Icons.favorite : Icons.favorite_border, supports, liked ? colors.error : colors.muted, () => _support(post)),
                      _action(saved ? Icons.bookmark : Icons.bookmark_border, "", saved ? colors.accent : colors.muted, () => _savePost(post)),
                      _action(Icons.ios_share_outlined, "", colors.muted, () {
                        final title = post["title"] as String? ?? "Employee Voice India";
                        final link = parsed?.url;
                        final text = link == null ? title : "$title\n$link";
                        Share.share(text, subject: title);
                      }),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _label(dynamic category) {
    final key = "$category";
    for (final item in postCategories) {
      if (item.$1 == key) return item.$2;
    }
    return key;
  }

  ({String label, String publisher, String url, String summary})? _newsBody(String body) {
    final topic = RegExp(r"^Topic: (.+)$", multiLine: true).firstMatch(body);
    final source = RegExp(r"^Source: (.+)$", multiLine: true).firstMatch(body);
    final url = RegExp(r"^https://\S+$", multiLine: true).firstMatch(body);
    if (topic == null || source == null || url == null) return null;
    final summary = body.split("\n").where((line) => line.isNotEmpty && !line.startsWith("Topic:") && !line.startsWith("Source:") && !line.startsWith("https://")).join("\n");
    return (label: topic.group(1)!, publisher: source.group(1)!, url: url.group(0)!, summary: summary);
  }

  Widget _newsStrip(AppColors colors, List<Map<String, dynamic>> news) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text("From official sources", style: TextStyle(color: colors.text, fontWeight: FontWeight.w700, fontSize: 14)),
          ),
          SizedBox(
            height: 118,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: news.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                final post = news[index];
                final parsed = _newsBody(post["body"] as String? ?? "");
                return SizedBox(
                  width: 240,
                  child: Material(
                    color: colors.card,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => context.push("/posts/${post["id"]}").then((_) => _refreshCurrent()),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(parsed?.publisher ?? "Official", maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: colors.secondary, fontSize: 11, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 6),
                            Text(post["title"] as String? ?? "", maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: colors.text, fontWeight: FontWeight.w600, fontSize: 14, height: 1.3)),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _action(IconData icon, String label, Color color, VoidCallback onTap) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [Icon(icon, size: 18, color: color), if (label.isNotEmpty) ...[const SizedBox(width: 4), Text(label, style: TextStyle(color: color, fontSize: 12))]]),
        ),
      ),
    );
  }
}

class FeedAppBar extends StatelessWidget {
  const FeedAppBar({super.key, required this.colors, required this.unread});
  final AppColors colors;
  final int unread;

  @override
  Widget build(BuildContext context) {
    final badge = unread > 99 ? "99+" : "$unread";
    return SizedBox(
      height: 64,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Image.asset("assets/brand/logo.png", width: 40, height: 40, fit: BoxFit.contain, semanticLabel: "Employee Voice India"),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Employee Voice India",
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: colors.text, fontSize: MediaQuery.sizeOf(context).width < 360 ? 15 : 18, fontWeight: FontWeight.w700),
                  ),
                  if (MediaQuery.sizeOf(context).width >= 340)
                    Text("Listen · Engage · Empower", style: TextStyle(color: colors.secondary, fontSize: 11, fontWeight: FontWeight.w500, letterSpacing: 0.2, height: 1.2)),
                ],
              ),
            ),
            IconButton(
              tooltip: "Search",
              onPressed: () => context.push("/explore"),
              icon: Icon(Icons.search, size: 24, color: colors.text),
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            ),
            Badge(
              isLabelVisible: unread > 0,
              backgroundColor: colors.error,
              label: Text(badge),
              child: IconButton(
                tooltip: "Notifications",
                onPressed: () => context.push("/alerts"),
                icon: Icon(Icons.notifications_outlined, size: 24, color: colors.text),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class FeedTimelineTabBar extends StatelessWidget {
  const FeedTimelineTabBar({super.key, required this.colors, required this.index, required this.onSelected});
  final AppColors colors;
  final int index;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    const labels = ["For you", "Following", "In my state"];
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: InkWell(
                onTap: () => onSelected(i),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(labels[i], maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: index == i ? FontWeight.w700 : FontWeight.w500, color: index == i ? colors.text : colors.secondary)),
                    const SizedBox(height: 10),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      height: 3,
                      width: index == i ? 72 : 0,
                      decoration: BoxDecoration(color: colors.saffron, borderRadius: BorderRadius.circular(3)),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class FeedTopicFilterBar extends StatelessWidget {
  const FeedTopicFilterBar({super.key, required this.colors, required this.categories, required this.selected, required this.onSelected});
  final AppColors colors;
  final List<(String, String)> categories;
  final String? selected;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        children: [
          _pill("All", null),
          for (final category in categories) _pill(category.$2, category.$1),
        ],
      ),
    );
  }

  Widget _pill(String label, String? value) {
    final active = selected == value;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: active ? colors.saffron : colors.card,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => onSelected(value),
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: active ? const Color(0xFF08182D) : colors.secondary)),
          ),
        ),
      ),
    );
  }
}

class PostScreen extends StatefulWidget {
  const PostScreen({super.key, required this.postId});
  final String postId;

  @override
  State<PostScreen> createState() => _PostScreenState();
}

class _PostScreenState extends State<PostScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _post;
  List<Map<String, dynamic>> _comments = [];
  final _comment = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final state = AppScope.of(context);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final post = await state.client.get("/api/v1/posts/${widget.postId}", bearer: state.access);
      final comments = await state.client.get("/api/v1/posts/${widget.postId}/comments", bearer: state.access);
      if (mounted) {
        setState(() {
          _post = post;
          _comments = (comments["items"] as List? ?? []).cast<Map<String, dynamic>>();
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _react() async {
    final state = AppScope.of(context);
    await state.client.post("/api/v1/posts/${widget.postId}/support", null, bearer: state.access);
    await _load();
  }

  Future<void> _commentSend() async {
    if (FormRules.postBody(_comment.text) != null) return;
    final state = AppScope.of(context);
    await state.client.post("/api/v1/posts/${widget.postId}/comments", {"body": _comment.text.trim()}, bearer: state.access);
    _comment.clear();
    await _load();
  }

  String _detailMeta(Map<String, dynamic> post) {
    final body = post["body"] as String? ?? "";
    final source = RegExp(r"^Source: (.+)$", multiLine: true).firstMatch(body);
    if (source != null) return "Employee Voice India · Source: ${source.group(1)}";
    return "${post["category"]} · ${post["authorDisplayName"] ?? "Member"}";
  }

  String _detailBody(String body) {
    if (!body.startsWith("Topic:")) return body;
    return body.split("\n").where((line) => line.isNotEmpty && !line.startsWith("Topic:") && !line.startsWith("Source:") && !line.startsWith("https://")).join("\n");
  }

  String? _newsUrl(String body) => RegExp(r"^https://\S+$", multiLine: true).firstMatch(body)?.group(0);

  Future<void> _block() async {
    final author = _post?["authorId"] as String?;
    if (author == null) return;
    final state = AppScope.of(context);
    await state.client.post("/api/v1/blocks", {"userId": author}, bearer: state.access);
    if (mounted) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final post = _post;
    return Scaffold(
      appBar: AppBar(
        title: const Text("Post"),
        actions: [
          if (post != null)
            IconButton(
              tooltip: "Report",
              icon: const Icon(Icons.flag_outlined),
              onPressed: () => context.push("/report/post/${widget.postId}"),
            ),
          if (post != null && post["authorId"] != null) IconButton(tooltip: "Block author", icon: const Icon(Icons.block), onPressed: _block),
        ],
      ),
      body: StatusBody(
        loading: _loading,
        error: _error,
        onRetry: _load,
        child: post == null
            ? const SizedBox.shrink()
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(post["title"] as String? ?? "", style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 8),
                  Text(_detailMeta(post)),
                  const SizedBox(height: 12),
                  Text(_detailBody(post["body"] as String? ?? "")),
                  if (_newsUrl(post["body"] as String? ?? "") != null)
                    TextButton(
                      onPressed: () => _openExternal(_newsUrl(post["body"] as String)!),
                      child: const Text("Read original article"),
                    ),
                  const SizedBox(height: 12),
                  OutlinedButton(onPressed: _react, child: Text("Support · ${post["supportCount"] ?? 0}")),
                  const Divider(height: 32),
                  for (final comment in _comments)
                    ListTile(
                      title: Text(comment["body"] as String? ?? ""),
                      subtitle: Text(comment["authorDisplayName"] as String? ?? "Member"),
                      trailing: IconButton(
                        tooltip: "Report comment",
                        icon: const Icon(Icons.flag_outlined),
                        onPressed: () => context.push("/report/comment/${comment["id"]}"),
                      ),
                    ),
                  TextField(
                    controller: _comment,
                    minLines: 2,
                    maxLines: 4,
                    decoration: const InputDecoration(labelText: "Comment", border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(onPressed: _commentSend, child: const Text("Add comment")),
                ],
              ),
      ),
    );
  }
}

class ReportScreen extends StatefulWidget {
  const ReportScreen({super.key, required this.kind, required this.targetId});
  final String kind;
  final String targetId;

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  String _reason = "harassment";
  final _details = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final state = AppScope.of(context);
    setState(() => _busy = true);
    try {
      await state.client.post("/api/v1/reports", {
        "targetType": widget.kind,
        "targetId": widget.targetId,
        "reason": _reason,
        "details": _details.text.trim(),
      }, bearer: state.access);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Report submitted.")));
        context.pop();
      }
    } on ApiException catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Report")),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<String>(
            initialValue: _reason,
            decoration: const InputDecoration(labelText: "Reason", border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(value: "harassment", child: Text("Harassment")),
              DropdownMenuItem(value: "personalData", child: Text("Personal data")),
              DropdownMenuItem(value: "spam", child: Text("Spam")),
              DropdownMenuItem(value: "other", child: Text("Other")),
            ],
            onChanged: (value) => setState(() => _reason = value ?? _reason),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _details,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(labelText: "What should a moderator know?", border: OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _busy ? null : _send, child: const Text("Submit report")),
        ],
      ),
    );
  }
}
