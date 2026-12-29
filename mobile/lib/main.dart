import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:url_launcher/url_launcher.dart';

const String _apiBaseUrl = 'https://hsm-cue-ai-api-edpv.onrender.com';
const Color _accent = Color(0xFF00E07A);
bool _isDark = true;
final ValueNotifier<ThemeMode> _themeMode = ValueNotifier(ThemeMode.dark);
Color get _bg => _isDark ? const Color(0xFF0B0F14) : const Color(0xFFF4F7F5);
Color get _surface => _isDark ? const Color(0xFF151B23) : Colors.white;
Color get _surface2 => _isDark ? const Color(0xFF1C242F) : const Color(0xFFE7EEE9);
Color get _muted => _isDark ? const Color(0xFF9AA7B4) : const Color(0xFF5B6B62);
Color get _ink => _isDark ? Colors.white : const Color(0xFF10201A);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const HsmCueApp());
}

class HsmCueApp extends StatelessWidget {
  const HsmCueApp({super.key});

  ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: dark ? const Color(0xFF0B0F14) : const Color(0xFFF4F7F5),
      colorScheme: ColorScheme.fromSeed(
        seedColor: _accent,
        brightness: brightness,
        surface: dark ? const Color(0xFF151B23) : Colors.white,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: dark ? const Color(0xFF0B0F14) : const Color(0xFFF4F7F5),
        foregroundColor: dark ? Colors.white : const Color(0xFF10201A),
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      drawerTheme: DrawerThemeData(
          backgroundColor: dark ? const Color(0xFF0E141B) : const Color(0xFFEFF4F0)),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? const Color(0xFF1C242F) : const Color(0xFFE7EEE9),
        hintStyle: TextStyle(color: dark ? const Color(0xFF9AA7B4) : const Color(0xFF5B6B62)),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
      ),
      cardTheme: CardThemeData(
        color: dark ? const Color(0xFF151B23) : Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: _themeMode,
      builder: (context, mode, _) {
        _isDark = mode == ThemeMode.dark;
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'HSM CUE AI',
          theme: _theme(Brightness.light),
          darkTheme: _theme(Brightness.dark),
          themeMode: mode,
          home: const HomeScreen(),
        );
      },
    );
  }
}

class _Msg {
  _Msg(this.text, this.isUser);
  final String text;
  final bool isUser;
}

class _Agent {
  _Agent({required this.id, required this.name, required this.description, this.custom = false});
  final String id;
  final String name;
  final String description;
  final bool custom;
}

class _Task {
  _Task({required this.id, required this.title, required this.done});
  final String id;
  final String title;
  bool done;
}

class _Appt {
  _Appt({required this.id, required this.title, required this.startsAt, required this.note});
  final String id;
  final String title;
  final String startsAt;
  final String note;
}

class _Fact {
  _Fact({required this.id, required this.text});
  final String id;
  final String text;
}

class _Goal {
  _Goal({required this.id, required this.title, required this.category, required this.target,
      required this.progress, required this.done, required this.entries});
  final String id;
  final String title;
  final String category;
  final String target;
  final int progress;
  final bool done;
  final List<Map<String, dynamic>> entries;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0; // 0 chat, 1 feed, 2 ideas, 3 goals, 4 memory, 5 agents, 6 tasks, 7 appts, 8 tools, 9 profile
  String _deviceId = '';
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final List<_Msg> _messages = [];
  bool _sending = false;
  bool _listening = false;
  String? _agentId;
  String _agentName = 'HSM CUE AI';
  List<Map<String, String>> _providers = [];
  String? _providerId;
  List<_Agent> _agents = [];
  List<_Task> _tasks = [];
  List<_Appt> _appts = [];
  List<_Fact> _facts = [];
  List<_Goal> _goals = [];
  List<Map<String, String>> _feedCards = [];
  List<Map<String, String>> _ideas = [];
  String _lang = 'ar';
  bool _loadingFeed = false;
  bool _loadingIdeas = false;
  bool _loadingLists = false;
  final SpeechToText _speech = SpeechToText();
  final FlutterTts _tts = FlutterTts();
  bool _speechReady = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString('hsm_device_id');
    if (id == null || id.isEmpty) {
      id = 'dev-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(999999)}';
      await prefs.setString('hsm_device_id', id);
    }
    _lang = prefs.getString('hsm_lang') ?? 'ar';
    _providerId = prefs.getString('hsm_provider');
    if (prefs.getBool('hsm_dark') == false) _themeMode.value = ThemeMode.light;
    final saved = prefs.getStringList('hsm_cue_chat_v2') ?? [];
    if (!mounted) return;
    setState(() {
      _deviceId = id!;
      _messages.addAll(saved.map((s) {
        final d = jsonDecode(s) as Map<String, dynamic>;
        return _Msg(d['t'] as String? ?? '', d['u'] as bool? ?? false);
      }));
    });
    _loadProviders();
    _refreshLists();
    _tts.setLanguage(_lang == 'ar' ? 'ar' : 'en-US');
    _tts.setSpeechRate(0.5);
  }

  Future<void> _saveChat() async {
    final prefs = await SharedPreferences.getInstance();
    final last = _messages.length > 60 ? _messages.sublist(_messages.length - 60) : _messages;
    await prefs.setStringList(
      'hsm_cue_chat_v2',
      last.map((m) => jsonEncode({'t': m.text, 'u': m.isUser})).toList(),
    );
  }

  Uri _uri(String path) => Uri.parse('$_apiBaseUrl$path');

  Future<void> _loadProviders() async {
    try {
      final r = await http.get(_uri('/v1/providers')).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return;
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      final raw = data['providers'];
      if (raw is! List || !mounted) return;
      setState(() {
        _providers = raw.whereType<Map<String, dynamic>>().map((e) => <String, String>{
              'id': e['id']?.toString() ?? '',
              'label': e['label']?.toString() ?? '',
              'model': e['model']?.toString() ?? '',
            }).where((e) => e['id']!.isNotEmpty).toList();
        _providerId ??= _providers.isEmpty ? null : _providers.first['id'];
      });
    } catch (_) {}
  }

  Future<void> _refreshLists() async {
    if (_deviceId.isEmpty) return;
    setState(() => _loadingLists = true);
    try {
      final results = await Future.wait([
        http.get(_uri('/v1/agents?device_id=$_deviceId')).timeout(const Duration(seconds: 30)),
        http.get(_uri('/v1/tasks?device_id=$_deviceId')).timeout(const Duration(seconds: 30)),
        http.get(_uri('/v1/appointments?device_id=$_deviceId')).timeout(const Duration(seconds: 30)),
        http.get(_uri('/v1/memory?device_id=$_deviceId')).timeout(const Duration(seconds: 30)),
        http.get(_uri('/v1/goals?device_id=$_deviceId')).timeout(const Duration(seconds: 30)),
      ]);
      if (!mounted) return;
      setState(() {
        if (results[0].statusCode == 200) {
          final d = jsonDecode(results[0].body) as Map<String, dynamic>;
          _agents = [
            ...((d['builtin'] as List?) ?? []).whereType<Map<String, dynamic>>().map(
                  (e) => _Agent(id: e['id']?.toString() ?? '', name: e['name']?.toString() ?? '', description: e['description']?.toString() ?? ''),
                ),
            ...((d['custom'] as List?) ?? []).whereType<Map<String, dynamic>>().map(
                  (e) => _Agent(id: e['id']?.toString() ?? '', name: e['name']?.toString() ?? '', description: e['instructions']?.toString() ?? '', custom: true),
                ),
          ];
        }
        if (results[1].statusCode == 200) {
          final d = jsonDecode(results[1].body) as Map<String, dynamic>;
          _tasks = ((d['tasks'] as List?) ?? []).whereType<Map<String, dynamic>>().map(
                (e) => _Task(id: e['id']?.toString() ?? '', title: e['title']?.toString() ?? '', done: e['done'] == true),
              ).toList();
        }
        if (results[2].statusCode == 200) {
          final d = jsonDecode(results[2].body) as Map<String, dynamic>;
          _appts = ((d['appointments'] as List?) ?? []).whereType<Map<String, dynamic>>().map(
                (e) => _Appt(id: e['id']?.toString() ?? '', title: e['title']?.toString() ?? '', startsAt: e['starts_at']?.toString() ?? '', note: e['note']?.toString() ?? ''),
              ).toList();
        }
        if (results.length > 3 && results[3].statusCode == 200) {
          final d = jsonDecode(results[3].body) as Map<String, dynamic>;
          _facts = ((d['facts'] as List?) ?? []).whereType<Map<String, dynamic>>().map(
                (e) => _Fact(id: e['id']?.toString() ?? '', text: e['text']?.toString() ?? ''),
              ).toList();
        }
        if (results.length > 4 && results[4].statusCode == 200) {
          final d = jsonDecode(results[4].body) as Map<String, dynamic>;
          _goals = ((d['goals'] as List?) ?? []).whereType<Map<String, dynamic>>().map(
                (e) => _Goal(
                  id: e['id']?.toString() ?? '',
                  title: e['title']?.toString() ?? '',
                  category: e['category']?.toString() ?? 'عام',
                  target: e['target']?.toString() ?? '',
                  progress: (e['progress'] as num?)?.toInt() ?? 0,
                  done: e['done'] == true,
                  entries: ((e['entries'] as List?) ?? []).whereType<Map<String, dynamic>>().toList(),
                ),
              ).toList();
        }
      });
    } catch (_) {
      _snack('تعذر الاتصال بالخادم، حاول تاني.');
    } finally {
      if (mounted) setState(() => _loadingLists = false);
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _send([String? preset]) async {
    final value = (preset ?? _controller.text).trim();
    if (value.isEmpty || _sending) return;
    setState(() {
      _messages.add(_Msg(value, true));
      _sending = true;
      _controller.clear();
    });
    _scrollDown();
    await _saveChat();
    try {
      final r = await http
          .post(_uri('/v1/chat'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'message': value,
                'language': _lang,
                'device_id': _deviceId,
                if (_providerId != null) 'provider_id': _providerId,
                if (_agentId != null) 'agent_id': _agentId,
              }))
          .timeout(const Duration(seconds: 60));
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      final reply = r.statusCode == 200
          ? (data['reply'] as String? ?? 'وصل رد غير مكتمل.')
          : 'معليش، الخادم مشغول هسة. حاول بعد شوية.';
      if (mounted) setState(() => _messages.add(_Msg(reply, false)));
    } catch (_) {
      if (mounted) {
        setState(() => _messages.add(_Msg('تعذر الاتصال بالخادم. اتأكد من النت وحاول تاني.', false)));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
      _scrollDown();
      await _saveChat();
    }
  }

  Future<void> _toggleVoice() async {
    if (_listening) {
      await _speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    if (!_speechReady) {
      _speechReady = await _speech.initialize(
        onError: (_) {
          if (mounted) setState(() => _listening = false);
        },
        onStatus: (s) {
          if ((s == 'done' || s == 'notListening') && mounted) {
            setState(() => _listening = false);
          }
        },
      );
    }
    if (!_speechReady) {
      _snack('الصوت ما متاح في الجهاز دا، أو إذن المايك مرفوض.');
      return;
    }
    final locales = await _speech.locales();
    final arabic = locales.where((l) => l.localeId.startsWith('ar')).toList();
    setState(() => _listening = true);
    await _speech.listen(
      localeId: arabic.isEmpty ? null : arabic.first.localeId,
      listenOptions: SpeechListenOptions(partialResults: true),
      onResult: (result) {
        _controller.text = result.recognizedWords;
        _controller.selection = TextSelection.fromPosition(
            TextPosition(offset: _controller.text.length));
        if (result.finalResult && mounted) setState(() => _listening = false);
      },
    );
  }

  Future<void> _speak(String text) async {
    await _tts.stop();
    await _tts.speak(text);
  }

  void _newChat() {
    setState(() {
      _messages.clear();
      _tab = 0;
    });
    _saveChat();
  }

  @override
  void dispose() {
    _controller.dispose();
    _scroll.dispose();
    _speech.cancel();
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = [_chatPage(), _feedPage(), _ideasPage(), _goalsPage(), _memoryPage(), _agentsPage(), _tasksPage(), _apptsPage(), _toolsPage(), _profilePage()];
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: Row(
            children: [
              Container(
                width: 32, height: 32,
                decoration: BoxDecoration(
                  color: _accent.withValues(alpha: .15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.auto_awesome, color: _accent, size: 18),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_tab == 0 ? _agentName : _titles[_tab],
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                        overflow: TextOverflow.ellipsis),
                    if (_tab == 0)
                      Text('مساعدك الشخصي الذكي', style: TextStyle(fontSize: 11, color: _muted)),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            if (_tab == 0)
              IconButton(tooltip: 'محادثة جديدة', onPressed: _newChat, icon: const Icon(Icons.edit_square)),
            if (_tab >= 1 && _tab <= 7)
              IconButton(tooltip: 'تحديث', onPressed: _tab == 1 ? _loadFeed : _tab == 2 ? _loadIdeas : _refreshLists, icon: const Icon(Icons.refresh)),
          ],
        ),
        drawer: _drawer(),
        body: SafeArea(child: pages[_tab]),
      ),
    );
  }

  static const _titles = ['المحادثة', 'الموجز', 'الأفكار', 'أهدافي', 'ذاكرتي', 'الوكلاء الذكيون', 'مهامك', 'مواعيدك', 'مركز الأدوات', 'حسابي'];

  Widget _drawer() {
    final items = <(IconData, String, int)>[
      (Icons.chat_bubble_outline, 'المحادثة', 0),
      (Icons.newspaper_outlined, 'الموجز', 1),
      (Icons.lightbulb_outline, 'الأفكار', 2),
      (Icons.flag_outlined, 'أهدافي', 3),
      (Icons.psychology_outlined, 'ذاكرتي', 4),
      (Icons.smart_toy_outlined, 'الوكلاء الذكيون', 5),
      (Icons.check_circle_outline, 'مهامك', 6),
      (Icons.calendar_month_outlined, 'مواعيدك', 7),
      (Icons.grid_view_outlined, 'مركز الأدوات', 8),
      (Icons.person_outline, 'حسابي', 9),
    ];
    return Drawer(
      child: SafeArea(
        child: ListView(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 6),
              child: Text('HSM CUE AI', style: TextStyle(color: _accent, fontSize: 20, fontWeight: FontWeight.w900)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Text('مساعدك الشخصي الذكي', style: TextStyle(color: _muted, fontSize: 12)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: _accent, foregroundColor: const Color(0xFF06130C)),
                onPressed: () {
                  Navigator.pop(context);
                  _newChat();
                },
                icon: const Icon(Icons.add),
                label: const Text('محادثة جديدة'),
              ),
            ),
            const SizedBox(height: 14),
            ...items.map((item) => ListTile(
                  leading: Icon(item.$1, color: _tab == item.$3 ? _accent : _muted),
                  title: Text(item.$2,
                      style: TextStyle(
                          color: _tab == item.$3 ? _ink : _muted,
                          fontWeight: _tab == item.$3 ? FontWeight.bold : FontWeight.normal)),
                  selected: _tab == item.$3,
                  selectedTileColor: _surface2,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  onTap: () {
                    Navigator.pop(context);
                    setState(() => _tab = item.$3);
                    if (item.$3 == 1) _loadFeed();
                    if (item.$3 == 2) _loadIdeas();
                    if (item.$3 >= 3 && item.$3 <= 7) _refreshLists();
                  },
                )),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text('HSM TECHNOLOGY', style: TextStyle(color: _muted, fontSize: 11)),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- chat ----------
  Widget _chatPage() {
    return Column(
      children: [
        Expanded(
          child: _messages.isEmpty && !_sending
              ? _emptyChat()
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                  itemCount: _messages.length + (_sending ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index == _messages.length) return const _TypingBubble();
                    return _bubble(_messages[index]);
                  },
                ),
        ),
        _inputBar(),
      ],
    );
  }

  Widget _emptyChat() {
    final suggestions = [
      'أها، نظّم لي يومي الليلة',
      'اكتب لي إعلان بيع تلفون في القضارف',
      'لخّص لي الفكرة دي في سطرين',
      'شنو أعمل عشان أزيد مبيعات بوتاتي؟',
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 40, 22, 16),
      children: [
        Center(
          child: Container(
            width: 64, height: 64,
            decoration: BoxDecoration(color: _accent.withValues(alpha: .13), borderRadius: BorderRadius.circular(20)),
            child: const Icon(Icons.auto_awesome, color: _accent, size: 32),
          ),
        ),
        const SizedBox(height: 18),
        const Center(child: Text('أهلاً بيك 👋', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900))),
        const SizedBox(height: 6),
        Center(child: Text('كيف أقدر أساعدك اليوم؟', style: TextStyle(color: _muted, fontSize: 15))),
        const SizedBox(height: 28),
        ...suggestions.map((s) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  alignment: AlignmentDirectional.centerStart,
                  foregroundColor: _ink,
                  side: const BorderSide(color: Color(0xFF26303C)),
                  backgroundColor: _surface,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
                onPressed: () => _send(s),
                child: Text(s),
              ),
            )),
      ],
    );
  }

  Widget _bubble(_Msg msg) {
    if (msg.isUser) {
      return Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Container(
          constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .78),
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
          decoration: BoxDecoration(
            color: const Color(0xFF123B2A),
            borderRadius: BorderRadius.circular(20),
          ),
          child: SelectableText(msg.text, style: const TextStyle(height: 1.55, fontSize: 15)),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 24, height: 24,
                decoration: BoxDecoration(color: _accent.withValues(alpha: .15), borderRadius: BorderRadius.circular(8)),
                child: const Icon(Icons.auto_awesome, color: _accent, size: 14),
              ),
              const SizedBox(width: 8),
              Text(_agentName, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted)),
            ],
          ),
          const SizedBox(height: 7),
          SelectableText(msg.text, style: const TextStyle(height: 1.65, fontSize: 15)),
          const SizedBox(height: 4),
          Row(
            children: [
              IconButton(
                tooltip: 'نسخ',
                visualDensity: VisualDensity.compact,
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: msg.text));
                  _snack('اتنسخ الرد.');
                },
                icon: Icon(Icons.copy_rounded, size: 16, color: _muted),
              ),
              IconButton(
                tooltip: 'اسمع الرد',
                visualDensity: VisualDensity.compact,
                onPressed: () => _speak(msg.text),
                icon: Icon(Icons.volume_up_outlined, size: 18, color: _muted),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _inputBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      child: Container(
        decoration: BoxDecoration(
          color: _surface,
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: const Color(0xFF26303C)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              tooltip: _listening ? 'وقف التسجيل' : 'اتكلم',
              onPressed: _toggleVoice,
              icon: Icon(_listening ? Icons.stop_circle : Icons.mic_none,
                  color: _listening ? Colors.redAccent : _muted),
            ),
            Expanded(
              child: TextField(
                controller: _controller,
                minLines: 1,
                maxLines: 5,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: InputDecoration(
                  hintText: _listening ? 'قاعد أسمعك...' : 'اكتب رسالتك هنا...',
                  filled: false,
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
                ),
              ),
            ),
            IconButton.filled(
              style: IconButton.styleFrom(backgroundColor: _accent, foregroundColor: const Color(0xFF06130C)),
              onPressed: _sending ? null : () => _send(),
              icon: _sending
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF06130C)))
                  : const Icon(Icons.arrow_upward),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- feed ----------
  Future<void> _loadFeed() async {
    if (_deviceId.isEmpty) return;
    setState(() => _loadingFeed = true);
    try {
      final r = await http.get(_uri('/v1/feed?device_id=$_deviceId')).timeout(const Duration(seconds: 30));
      if (r.statusCode == 200 && mounted) {
        final d = jsonDecode(r.body) as Map<String, dynamic>;
        setState(() {
          _feedCards = ((d['cards'] as List?) ?? []).whereType<Map<String, dynamic>>().map(
                (e) => <String, String>{
                  'icon': e['icon']?.toString() ?? '',
                  'title': e['title']?.toString() ?? '',
                  'body': e['body']?.toString() ?? '',
                }).toList();
        });
      }
    } catch (_) {
      _snack('تعذر تحميل الموجز.');
    } finally {
      if (mounted) setState(() => _loadingFeed = false);
    }
  }

  IconData _feedIcon(String icon) => switch (icon) {
        'calendar' => Icons.calendar_month_outlined,
        'tasks' => Icons.check_circle_outline,
        'done' => Icons.celebration_outlined,
        'goals' => Icons.flag_outlined,
        'tip' => Icons.lightbulb_outline,
        _ => Icons.auto_awesome,
      };

  Widget _feedPage() {
    if (_loadingFeed && _feedCards.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: _accent));
    }
    return RefreshIndicator(
      onRefresh: _loadFeed,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('موجز يومك من مهامك ومواعيدك وأهدافك الحقيقية.', style: TextStyle(color: _muted)),
          const SizedBox(height: 14),
          if (_feedCards.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 30),
              child: Center(child: OutlinedButton.icon(
                onPressed: _loadFeed,
                icon: const Icon(Icons.refresh),
                label: const Text('حمّل الموجز'),
              )),
            ),
          ..._feedCards.map((card) => Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Icon(_feedIcon(card['icon'] ?? ''), color: _accent, size: 20),
                        const SizedBox(width: 8),
                        Text(card['title'] ?? '', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                      ]),
                      const SizedBox(height: 8),
                      Text(card['body'] ?? '', style: TextStyle(color: _muted, height: 1.6)),
                    ],
                  ),
                ),
              )),
        ],
      ),
    );
  }

  // ---------- ideas ----------
  Future<void> _loadIdeas() async {
    if (_deviceId.isEmpty) return;
    setState(() => _loadingIdeas = true);
    try {
      final r = await http
          .get(_uri('/v1/ideas?device_id=$_deviceId&language=$_lang'))
          .timeout(const Duration(seconds: 60));
      if (r.statusCode == 200 && mounted) {
        final d = jsonDecode(r.body) as Map<String, dynamic>;
        setState(() {
          _ideas = ((d['ideas'] as List?) ?? []).whereType<Map<String, dynamic>>().map(
                (e) => <String, String>{
                  'title': e['title']?.toString() ?? '',
                  'prompt': e['prompt']?.toString() ?? '',
                }).toList();
        });
      }
    } catch (_) {
      _snack('تعذر تحميل الأفكار.');
    } finally {
      if (mounted) setState(() => _loadingIdeas = false);
    }
  }

  Widget _ideasPage() {
    if (_loadingIdeas && _ideas.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: _accent));
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('أفكار جاهزة حسب أهدافك وذاكرتك. اضغط أي فكرة وتبدأ المحادثة.', style: TextStyle(color: _muted)),
        const SizedBox(height: 14),
        if (_ideas.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 30),
            child: Center(child: OutlinedButton.icon(
              onPressed: _loadIdeas,
              icon: const Icon(Icons.lightbulb_outline),
              label: const Text('جيب أفكار'),
            )),
          ),
        ..._ideas.map((idea) => Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const Icon(Icons.lightbulb_outline, color: _accent),
                title: Text(idea['title'] ?? '', style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(idea['prompt'] ?? '', style: TextStyle(color: _muted, height: 1.4)),
                trailing: Icon(Icons.chevron_left, color: _muted),
                onTap: () {
                  setState(() => _tab = 0);
                  _send(idea['prompt']);
                },
              ),
            )),
        OutlinedButton.icon(onPressed: _loadIdeas, icon: const Icon(Icons.refresh), label: const Text('أفكار جديدة')),
      ],
    );
  }

  // ---------- goals ----------
  Widget _goalsPage() {
    if (_loadingLists && _goals.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: _accent));
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('أهدافك وتقدمك، محفوظة في الخادم.', style: TextStyle(color: _muted)),
        const SizedBox(height: 14),
        if (_goals.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 30),
            child: Center(child: Text('ما عندك أهداف لسة. ضيف أول هدف 👇', style: TextStyle(color: _muted))),
          ),
        ..._goals.map((goal) => Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Icon(goal.done ? Icons.celebration_outlined : Icons.flag_outlined, color: _accent),
                      const SizedBox(width: 8),
                      Expanded(child: Text(goal.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
                      IconButton(
                        tooltip: 'حذف',
                        icon: Icon(Icons.delete_outline, color: _muted),
                        onPressed: () => _deleteGoal(goal),
                      ),
                    ]),
                    Text('${goal.category}${goal.target.isEmpty ? '' : ' • ${goal.target}'}',
                        style: TextStyle(color: _muted, fontSize: 12)),
                    const SizedBox(height: 10),
                    LinearProgressIndicator(
                      value: goal.progress / 100,
                      backgroundColor: _surface2,
                      color: _accent,
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    const SizedBox(height: 6),
                    Text(goal.done ? 'اكتمل ✅' : 'التقدم ${goal.progress}%',
                        style: TextStyle(color: _muted, fontSize: 12)),
                    if (goal.entries.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      ...goal.entries.take(3).map((e) => Text(
                            '• ${e['note'] ?? ''} (${e['progress'] ?? goal.progress}%)',
                            style: TextStyle(color: _muted, fontSize: 12, height: 1.5),
                          )),
                    ],
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () => _addGoalEntry(goal),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('سجّل تقدم'),
                    ),
                  ],
                ),
              ),
            )),
        OutlinedButton.icon(onPressed: _addGoal, icon: const Icon(Icons.add), label: const Text('هدف جديد')),
      ],
    );
  }

  void _addGoal() {
    final titleC = TextEditingController();
    final targetC = TextEditingController();
    var category = 'عام';
    showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('هدف جديد'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: titleC, autofocus: true,
                  decoration: const InputDecoration(labelText: 'الهدف شنو؟')),
              const SizedBox(height: 10),
              TextField(controller: targetC,
                  decoration: const InputDecoration(labelText: 'الهدف النهائي (اختياري)')),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: category,
                decoration: const InputDecoration(labelText: 'التصنيف'),
                items: ['عام', 'مال', 'عمل', 'صحة', 'تعلم', 'علاقات']
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) => setLocal(() => category = v ?? 'عام'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () async {
                final title = titleC.text.trim();
                if (title.isEmpty) return;
                Navigator.pop(dialogContext);
                try {
                  final r = await http.post(_uri('/v1/goals'),
                      headers: {'Content-Type': 'application/json'},
                      body: jsonEncode({
                        'device_id': _deviceId,
                        'title': title,
                        'category': category,
                        'target': targetC.text.trim(),
                      })).timeout(const Duration(seconds: 30));
                  _snack(r.statusCode == 200 ? 'اتحفظ الهدف 🎯' : 'تعذر حفظ الهدف.');
                  _refreshLists();
                } catch (_) {
                  _snack('تعذر الاتصال بالخادم.');
                }
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    ).then((_) {
      titleC.dispose();
      targetC.dispose();
    });
  }

  void _addGoalEntry(_Goal goal) {
    final noteC = TextEditingController();
    var progress = goal.progress.toDouble();
    showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text('تقدم: ${goal.title}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: noteC, autofocus: true,
                  decoration: const InputDecoration(labelText: 'عملت شنو؟')),
              const SizedBox(height: 14),
              Text('التقدم: ${progress.round()}%'),
              Slider(
                value: progress,
                min: 0,
                max: 100,
                divisions: 20,
                activeColor: _accent,
                onChanged: (v) => setLocal(() => progress = v),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () async {
                final note = noteC.text.trim();
                if (note.isEmpty) return;
                Navigator.pop(dialogContext);
                try {
                  final r = await http.post(_uri('/v1/goals/${goal.id}/entries'),
                      headers: {'Content-Type': 'application/json'},
                      body: jsonEncode({
                        'device_id': _deviceId,
                        'note': note,
                        'progress': progress.round(),
                      })).timeout(const Duration(seconds: 30));
                  _snack(r.statusCode == 200 ? 'اتسجل التقدم ✅' : 'تعذر الحفظ.');
                  _refreshLists();
                } catch (_) {
                  _snack('تعذر الاتصال بالخادم.');
                }
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    ).then((_) => noteC.dispose());
  }

  Future<void> _deleteGoal(_Goal goal) async {
    try {
      final r = await http.delete(_uri('/v1/goals/${goal.id}?device_id=$_deviceId'))
          .timeout(const Duration(seconds: 30));
      if (r.statusCode == 200) _refreshLists();
    } catch (_) {
      _snack('تعذر الاتصال بالخادم.');
    }
  }

  // ---------- memory ----------
  Widget _memoryPage() {
    if (_loadingLists && _facts.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: _accent));
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('حقائق محفوظة عنك، المساعد بيستعملها في المحادثة. قول ليهو «تذكر أن...» أو ضيفها هنا.',
            style: TextStyle(color: _muted, height: 1.5)),
        const SizedBox(height: 14),
        if (_facts.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 30),
            child: Center(child: Text('الذاكرة فاضية لسة.', style: TextStyle(color: _muted))),
          ),
        ..._facts.map((fact) => Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const Icon(Icons.psychology_outlined, color: _accent),
                title: Text(fact.text, style: const TextStyle(height: 1.5)),
                trailing: IconButton(
                  tooltip: 'حذف',
                  icon: Icon(Icons.delete_outline, color: _muted),
                  onPressed: () => _deleteFact(fact),
                ),
              ),
            )),
        OutlinedButton.icon(onPressed: _addFact, icon: const Icon(Icons.add), label: const Text('أضف حقيقة')),
      ],
    );
  }

  void _addFact() {
    final textC = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حقيقة جديدة'),
        content: TextField(controller: textC, autofocus: true, minLines: 1, maxLines: 3,
            decoration: const InputDecoration(labelText: 'مثلاً: مشروعي اسمه HSM')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () async {
              final text = textC.text.trim();
              if (text.isEmpty) return;
              Navigator.pop(dialogContext);
              try {
                final r = await http.post(_uri('/v1/memory'),
                    headers: {'Content-Type': 'application/json'},
                    body: jsonEncode({'device_id': _deviceId, 'text': text}))
                    .timeout(const Duration(seconds: 30));
                _snack(r.statusCode == 200 ? 'اتحفظت في الذاكرة ✅' : 'تعذر الحفظ.');
                _refreshLists();
              } catch (_) {
                _snack('تعذر الاتصال بالخادم.');
              }
            },
            child: const Text('حفظ'),
          ),
        ],
      ),
    ).then((_) => textC.dispose());
  }

  Future<void> _deleteFact(_Fact fact) async {
    try {
      final r = await http.delete(_uri('/v1/memory/${fact.id}?device_id=$_deviceId'))
          .timeout(const Duration(seconds: 30));
      if (r.statusCode == 200) _refreshLists();
    } catch (_) {
      _snack('تعذر الاتصال بالخادم.');
    }
  }

  // ---------- agents ----------
  Widget _agentsPage() {
    if (_loadingLists && _agents.isEmpty) return const Center(child: CircularProgressIndicator(color: _accent));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('اختار وكيل واتونس معاهو، أو اعمل وكيلك الخاص.', style: TextStyle(color: _muted)),
        const SizedBox(height: 14),
        ..._agents.map((agent) => Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: _accent.withValues(alpha: .14),
                  child: const Icon(Icons.smart_toy_outlined, color: _accent),
                ),
                title: Text(agent.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(agent.description, style: TextStyle(color: _muted, height: 1.4)),
                trailing: agent.custom
                    ? IconButton(
                        tooltip: 'حذف',
                        icon: Icon(Icons.delete_outline, color: _muted),
                        onPressed: () => _deleteAgent(agent),
                      )
                    : Icon(Icons.chevron_left, color: _muted),
                onTap: () {
                  setState(() {
                    _agentId = agent.id == 'personal' ? null : agent.id;
                    _agentName = agent.name;
                    _tab = 0;
                  });
                  _snack('بتتونس هسة مع ${agent.name}');
                },
              ),
            )),
        const SizedBox(height: 6),
        OutlinedButton.icon(onPressed: _addAgent, icon: const Icon(Icons.add), label: const Text('إنشاء وكيل جديد')),
        const SizedBox(height: 12),
        const Text('مدير البريد بيشتغل على نص الإيميل البتلصقو في المحادثة، وبيعمل مسودة بس — ما بيرسل أي شيء بدون موافقتك.',
            style: TextStyle(color: _muted, fontSize: 12, height: 1.5)),
      ],
    );
  }

  Future<void> _deleteAgent(_Agent agent) async {
    try {
      final r = await http.delete(_uri('/v1/agents/${agent.id}?device_id=$_deviceId'))
          .timeout(const Duration(seconds: 30));
      if (r.statusCode == 200) {
        _snack('اتحذف الوكيل.');
        _refreshLists();
      } else {
        _snack('تعذر الحذف.');
      }
    } catch (_) {
      _snack('تعذر الاتصال بالخادم.');
    }
  }

  void _addAgent() {
    final nameC = TextEditingController();
    final goalC = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إنشاء وكيل جديد'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameC, decoration: const InputDecoration(labelText: 'اسم الوكيل')),
            const SizedBox(height: 10),
            TextField(controller: goalC, minLines: 2, maxLines: 4,
                decoration: const InputDecoration(labelText: 'تعليمات الوكيل (يعمل شنو وكيف يتكلم)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () async {
              final name = nameC.text.trim();
              final goal = goalC.text.trim();
              if (name.isEmpty || goal.isEmpty) return;
              Navigator.pop(dialogContext);
              try {
                final r = await http.post(_uri('/v1/agents'),
                    headers: {'Content-Type': 'application/json'},
                    body: jsonEncode({'device_id': _deviceId, 'name': name, 'instructions': goal}))
                    .timeout(const Duration(seconds: 30));
                _snack(r.statusCode == 200 ? 'اتعمل الوكيل ✅' : 'تعذر إنشاء الوكيل.');
                _refreshLists();
              } catch (_) {
                _snack('تعذر الاتصال بالخادم.');
              }
            },
            child: const Text('إنشاء'),
          ),
        ],
      ),
    ).then((_) {
      nameC.dispose();
      goalC.dispose();
    });
  }

  // ---------- tasks ----------
  Widget _tasksPage() {
    if (_loadingLists && _tasks.isEmpty) return const Center(child: CircularProgressIndicator(color: _accent));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('مهامك محفوظة في الخادم ومرتبطة بجهازك.', style: TextStyle(color: _muted)),
        const SizedBox(height: 14),
        if (_tasks.isEmpty)
          const Padding(padding: EdgeInsets.symmetric(vertical: 30),
              child: Center(child: Text('ما عندك مهام لسة. ضيف أول مهمة 👇', style: TextStyle(color: _muted)))),
        ..._tasks.map((task) => Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: CheckboxListTile(
                value: task.done,
                activeColor: _accent,
                checkColor: const Color(0xFF06130C),
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(task.title,
                    style: TextStyle(decoration: task.done ? TextDecoration.lineThrough : null,
                        color: task.done ? _muted : _ink)),
                secondary: IconButton(
                  tooltip: 'حذف',
                  icon: Icon(Icons.delete_outline, color: _muted),
                  onPressed: () => _deleteTask(task),
                ),
                onChanged: (value) => _toggleTask(task, value ?? false),
              ),
            )),
        OutlinedButton.icon(onPressed: _addTask, icon: const Icon(Icons.add), label: const Text('إضافة مهمة')),
      ],
    );
  }

  Future<void> _toggleTask(_Task task, bool done) async {
    setState(() => task.done = done);
    try {
      await http.patch(_uri('/v1/tasks/${task.id}?device_id=$_deviceId'),
          headers: {'Content-Type': 'application/json'}, body: jsonEncode({'done': done}))
          .timeout(const Duration(seconds: 30));
    } catch (_) {
      _snack('تعذر الحفظ في الخادم.');
    }
  }

  Future<void> _deleteTask(_Task task) async {
    try {
      final r = await http.delete(_uri('/v1/tasks/${task.id}?device_id=$_deviceId'))
          .timeout(const Duration(seconds: 30));
      if (r.statusCode == 200) _refreshLists();
    } catch (_) {
      _snack('تعذر الاتصال بالخادم.');
    }
  }

  void _addTask() {
    final titleC = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('مهمة جديدة'),
        content: TextField(controller: titleC, autofocus: true,
            decoration: const InputDecoration(labelText: 'عنوان المهمة')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () async {
              final title = titleC.text.trim();
              if (title.isEmpty) return;
              Navigator.pop(dialogContext);
              try {
                final r = await http.post(_uri('/v1/tasks'),
                    headers: {'Content-Type': 'application/json'},
                    body: jsonEncode({'device_id': _deviceId, 'title': title}))
                    .timeout(const Duration(seconds: 30));
                if (r.statusCode == 200) _refreshLists();
              } catch (_) {
                _snack('تعذر الاتصال بالخادم.');
              }
            },
            child: const Text('حفظ'),
          ),
        ],
      ),
    ).then((_) => titleC.dispose());
  }

  // ---------- appointments ----------
  Widget _apptsPage() {
    if (_loadingLists && _appts.isEmpty) return const Center(child: CircularProgressIndicator(color: _accent));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('مواعيدك محفوظة في الخادم، والجاية منها بتظهر في الموجز. إشعارات التلفون لسة ما اتوصلت.', style: TextStyle(color: _muted)),
        const SizedBox(height: 14),
        if (_appts.isEmpty)
          const Padding(padding: EdgeInsets.symmetric(vertical: 30),
              child: Center(child: Text('ما عندك مواعيد لسة. ضيف أول موعد 👇', style: TextStyle(color: _muted)))),
        ..._appts.map((appt) => Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: _accent.withValues(alpha: .14),
                  child: const Icon(Icons.event_outlined, color: _accent),
                ),
                title: Text(appt.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${_fmtDate(appt.startsAt)}${appt.note.isEmpty ? '' : '\n${appt.note}'}',
                    style: TextStyle(color: _muted, height: 1.4)),
                trailing: IconButton(
                  tooltip: 'حذف',
                  icon: Icon(Icons.delete_outline, color: _muted),
                  onPressed: () => _deleteAppt(appt),
                ),
              ),
            )),
        OutlinedButton.icon(onPressed: _addAppt, icon: const Icon(Icons.add), label: const Text('إضافة موعد')),
      ],
    );
  }

  String _fmtDate(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return iso;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)}  ${two(dt.hour)}:${two(dt.minute)}';
  }

  Future<void> _deleteAppt(_Appt appt) async {
    try {
      final r = await http.delete(_uri('/v1/appointments/${appt.id}?device_id=$_deviceId'))
          .timeout(const Duration(seconds: 30));
      if (r.statusCode == 200) _refreshLists();
    } catch (_) {
      _snack('تعذر الاتصال بالخادم.');
    }
  }

  Future<void> _addAppt() async {
    final titleC = TextEditingController();
    final noteC = TextEditingController();
    DateTime? pickedDate;
    TimeOfDay? pickedTime;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('موعد جديد'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: titleC, decoration: const InputDecoration(labelText: 'عنوان الموعد')),
              const SizedBox(height: 10),
              TextField(controller: noteC, decoration: const InputDecoration(labelText: 'ملحوظة (اختياري)')),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.calendar_today_outlined, size: 16),
                      label: Text(pickedDate == null ? 'التاريخ' : '${pickedDate!.year}-${pickedDate!.month}-${pickedDate!.day}'),
                      onPressed: () async {
                        final d = await showDatePicker(
                          context: context,
                          initialDate: DateTime.now(),
                          firstDate: DateTime.now().subtract(const Duration(days: 1)),
                          lastDate: DateTime.now().add(const Duration(days: 365 * 2)),
                        );
                        if (d != null) setLocal(() => pickedDate = d);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.schedule_outlined, size: 16),
                      label: Text(pickedTime == null ? 'الوقت' : pickedTime!.format(context)),
                      onPressed: () async {
                        final t = await showTimePicker(context: context, initialTime: TimeOfDay.now());
                        if (t != null) setLocal(() => pickedTime = t);
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('حفظ')),
          ],
        ),
      ),
    );
    final title = titleC.text.trim();
    final note = noteC.text.trim();
    titleC.dispose();
    noteC.dispose();
    if (ok != true || title.isEmpty || pickedDate == null) {
      if (ok == true) _snack('لازم عنوان وتاريخ للموعد.');
      return;
    }
    final time = pickedTime ?? const TimeOfDay(hour: 9, minute: 0);
    final dt = DateTime(pickedDate!.year, pickedDate!.month, pickedDate!.day, time.hour, time.minute);
    try {
      final r = await http.post(_uri('/v1/appointments'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'device_id': _deviceId,
            'title': title,
            'starts_at': dt.toUtc().toIso8601String(),
            'note': note,
          })).timeout(const Duration(seconds: 30));
      _snack(r.statusCode == 200 ? 'اتحفظ الموعد ✅' : 'تعذر حفظ الموعد.');
      _refreshLists();
    } catch (_) {
      _snack('تعذر الاتصال بالخادم.');
    }
  }

  // ---------- tools & profile ----------
  Widget _toolsPage() {
    final tools = <(IconData, String, String, VoidCallback)>[
      (Icons.newspaper_outlined, 'الموجز', 'موجز يومك من مهامك ومواعيدك وأهدافك', () { setState(() => _tab = 1); _loadFeed(); }),
      (Icons.lightbulb_outline, 'الأفكار', 'أفكار جاهزة حسب أهدافك وذاكرتك', () { setState(() => _tab = 2); _loadIdeas(); }),
      (Icons.flag_outlined, 'أهدافي', 'أهدافك وتقدمك', () { setState(() => _tab = 3); _refreshLists(); }),
      (Icons.psychology_outlined, 'ذاكرتي', 'حقائق محفوظة عنك', () { setState(() => _tab = 4); _refreshLists(); }),
      (Icons.smart_toy_outlined, 'الوكلاء الذكيون', 'مساعد شخصي، مدير بريد، منسق مواعيد', () => setState(() => _tab = 5)),
      (Icons.check_circle_outline, 'المهام', 'نظّم يومك وتابع إنجازك', () => setState(() => _tab = 6)),
      (Icons.calendar_month_outlined, 'المواعيد', 'مواعيدك وتذكيراتك', () => setState(() => _tab = 7)),
      (Icons.mic_none, 'المساعد الصوتي', 'اتكلم من زر المايك في المحادثة واسمع الرد', () => setState(() => _tab = 0)),
      (Icons.hub_outlined, 'مكتبة مواقع الذكاء الاصطناعي', 'أدوات محادثة وصور وفيديو وبرمجة', () {
        Navigator.push(context, MaterialPageRoute(builder: (_) => const _AiDirectoryScreen()));
      }),
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        ...tools.map((tool) => Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: Icon(tool.$1, color: _accent),
                title: Text(tool.$2, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(tool.$3, style: TextStyle(color: _muted)),
                trailing: Icon(Icons.chevron_left, color: _muted),
                onTap: tool.$4,
              ),
            )),
        const SizedBox(height: 8),
        const Text('الهاتف والمحفظة والبريد المباشر لسة ما اتوصلوا — بيحتاجوا ربط وصلاحيات منك أول.',
            style: TextStyle(color: _muted, fontSize: 12, height: 1.5)),
      ],
    );
  }

  Widget _profilePage() {
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        CircleAvatar(radius: 36, backgroundColor: _surface2,
            child: const Icon(Icons.person, size: 38, color: _accent)),
        const SizedBox(height: 12),
        const Center(child: Text('حساب HSM', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800))),
        Center(child: Text('الإعدادات والخصوصية', style: TextStyle(color: _muted))),
        const SizedBox(height: 22),
        if (_providers.isNotEmpty)
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: DropdownButtonFormField<String>(
                value: _providers.any((p) => p['id'] == _providerId) ? _providerId : null,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'مزود الذكاء الاصطناعي', filled: false, border: InputBorder.none),
                items: _providers.map((p) => DropdownMenuItem<String>(
                      value: p['id'],
                      child: Text((p['model'] ?? '').isEmpty ? (p['label'] ?? '') : '${p['label']} — ${p['model']}',
                          overflow: TextOverflow.ellipsis),
                    )).toList(),
                onChanged: (value) async {
                  setState(() => _providerId = value);
                  final prefs = await SharedPreferences.getInstance();
                  if (value != null) await prefs.setString('hsm_provider', value);
                },
              ),
            ),
          ),
        Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading: const Icon(Icons.language, color: _accent),
            title: const Text('لغة الرد'),
            subtitle: Text(_lang == 'ar' ? 'العربية (سوداني)' : 'English', style: TextStyle(color: _muted)),
            trailing: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'ar', label: Text('عربي')),
                ButtonSegment(value: 'en', label: Text('EN')),
              ],
              selected: {_lang},
              onSelectionChanged: (selection) async {
                setState(() => _lang = selection.first);
                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('hsm_lang', _lang);
                _tts.setLanguage(_lang == 'ar' ? 'ar' : 'en-US');
              },
            ),
          ),
        ),
        Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: SwitchListTile(
            secondary: const Icon(Icons.dark_mode_outlined, color: _accent),
            title: const Text('المظهر الداكن'),
            subtitle: Text(_themeMode.value == ThemeMode.dark ? 'داكن' : 'فاتح', style: TextStyle(color: _muted)),
            value: _themeMode.value == ThemeMode.dark,
            activeThumbColor: _accent,
            onChanged: (dark) async {
              _themeMode.value = dark ? ThemeMode.dark : ThemeMode.light;
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('hsm_dark', dark);
              if (mounted) setState(() {});
            },
          ),
        ),
        _settingTile(Icons.psychology_outlined, 'ذاكرتي', '${_facts.length} حقيقة محفوظة',
            onTap: () { setState(() => _tab = 4); _refreshLists(); }),
        _settingTile(Icons.flag_outlined, 'أهدافي', '${_goals.where((g) => !g.done).length} هدف شغال',
            onTap: () { setState(() => _tab = 3); _refreshLists(); }),
        _settingTile(Icons.delete_sweep_outlined, 'مسح المحادثة', 'يمسح محادثة الجهاز دا بس', onTap: _newChat),
        _settingTile(Icons.delete_forever_outlined, 'مسح كل بياناتي', 'ذاكرة وأهداف ومهام ومواعيد ووكلاء من الخادم',
            onTap: _deleteAllData),
        _settingTile(Icons.info_outline, 'حول التطبيق', 'HSM CUE AI — ذاكرة وأهداف وموجز وأفكار ووكلاء'),
        const SizedBox(height: 8),
        Text('بياناتك مرتبطة بجهازك دا بس، وما في حساب أو كلمة سر. الصور والملفات وإشعارات التلفون لسة ما اتوصلت.',
            style: TextStyle(color: _muted, fontSize: 12, height: 1.5)),
      ],
    );
  }

  Future<void> _deleteAllData() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('مسح كل بياناتي؟'),
        content: const Text('حيتمسح من الخادم: الذاكرة والأهداف والمهام والمواعيد والوكلاء المخصصين وسجل المحادثة. ما بيترجع.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('امسح الكل'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final r = await http.delete(_uri('/v1/data?device_id=$_deviceId'))
          .timeout(const Duration(seconds: 30));
      if (r.statusCode == 200) {
        _newChat();
        setState(() {
          _facts = [];
          _goals = [];
          _tasks = [];
          _appts = [];
          _feedCards = [];
        });
        _snack('اتمسحت كل بياناتك من الخادم.');
        _refreshLists();
      } else {
        _snack('تعذر المسح.');
      }
    } catch (_) {
      _snack('تعذر الاتصال بالخادم.');
    }
  }

  Widget _settingTile(IconData icon, String title, String subtitle, {VoidCallback? onTap}) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: Icon(icon, color: _accent),
        title: Text(title),
        subtitle: Text(subtitle, style: TextStyle(color: _muted)),
        trailing: Icon(Icons.chevron_left, color: _muted),
        onTap: onTap ?? () => _snack(subtitle),
      ),
    );
  }
}

class _TypingBubble extends StatefulWidget {
  const _TypingBubble();

  @override
  State<_TypingBubble> createState() => _TypingBubbleState();
}

class _TypingBubbleState extends State<_TypingBubble> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14, top: 2),
      child: Row(
        children: [
          Container(
            width: 24, height: 24,
            decoration: BoxDecoration(color: _accent.withValues(alpha: .15), borderRadius: BorderRadius.circular(8)),
            child: const Icon(Icons.auto_awesome, color: _accent, size: 14),
          ),
          const SizedBox(width: 10),
          AnimatedBuilder(
            animation: _c,
            builder: (context, _) => Row(
              children: List.generate(3, (i) {
                final phase = ((_c.value * 3) - i).clamp(0.0, 1.0);
                final scale = 0.6 + 0.4 * (phase < 0.5 ? phase * 2 : (1 - phase) * 2);
                return Container(
                  width: 7 * scale, height: 7 * scale,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(color: _muted, shape: BoxShape.circle),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}

class _AiService {
  const _AiService(this.name, this.category, this.description, this.url);
  final String name;
  final String category;
  final String description;
  final String url;
}

class _AiDirectoryScreen extends StatefulWidget {
  const _AiDirectoryScreen();

  @override
  State<_AiDirectoryScreen> createState() => _AiDirectoryScreenState();
}

class _AiDirectoryScreenState extends State<_AiDirectoryScreen> {
  final _searchController = TextEditingController();
  String _category = 'الكل';

  static const _categories = ['الكل', 'محادثة وبحث', 'صور وتصميم', 'فيديو وصوت', 'برمجة', 'إنتاجية'];
  static const _services = <_AiService>[
    _AiService('ChatGPT', 'محادثة وبحث', 'مساعد للمحادثة والكتابة والتحليل', 'https://chatgpt.com'),
    _AiService('Claude', 'محادثة وبحث', 'مساعد للكتابة والتحليل والبرمجة', 'https://claude.ai'),
    _AiService('Gemini', 'محادثة وبحث', 'مساعد ذكاء اصطناعي من Google', 'https://gemini.google.com'),
    _AiService('Perplexity', 'محادثة وبحث', 'بحث وإجابات مع مصادر', 'https://www.perplexity.ai'),
    _AiService('Microsoft Copilot', 'محادثة وبحث', 'مساعد للبحث والإنتاجية', 'https://copilot.microsoft.com'),
    _AiService('Midjourney', 'صور وتصميم', 'إنشاء الصور بالذكاء الاصطناعي', 'https://www.midjourney.com'),
    _AiService('Leonardo AI', 'صور وتصميم', 'إنشاء الصور والأصول الإبداعية', 'https://leonardo.ai'),
    _AiService('Ideogram', 'صور وتصميم', 'تصميم الصور والنصوص البصرية', 'https://ideogram.ai'),
    _AiService('Canva', 'صور وتصميم', 'تصميمات وأدوات ذكاء اصطناعي', 'https://www.canva.com'),
    _AiService('Runway', 'فيديو وصوت', 'إنشاء وتحرير الفيديو بالذكاء الاصطناعي', 'https://runwayml.com'),
    _AiService('Kling AI', 'فيديو وصوت', 'إنشاء الفيديو من النص والصور', 'https://klingai.com'),
    _AiService('Pika', 'فيديو وصوت', 'إنشاء وتحرير مقاطع الفيديو', 'https://pika.art'),
    _AiService('ElevenLabs', 'فيديو وصوت', 'توليد الأصوات وتحويل النص إلى كلام', 'https://elevenlabs.io'),
    _AiService('Suno', 'فيديو وصوت', 'إنشاء الموسيقى والأغاني', 'https://suno.com'),
    _AiService('GitHub Copilot', 'برمجة', 'مساعد برمجي داخل بيئة التطوير', 'https://github.com/features/copilot'),
    _AiService('Cursor', 'برمجة', 'محرر برمجي بمساعدة الذكاء الاصطناعي', 'https://cursor.com'),
    _AiService('Replit', 'برمجة', 'برمجة وبناء تطبيقات عبر المتصفح', 'https://replit.com'),
    _AiService('Lovable', 'برمجة', 'بناء تطبيقات ومواقع بمساعدة AI', 'https://lovable.dev'),
    _AiService('Notion AI', 'إنتاجية', 'تنظيم الملاحظات والعمل والكتابة', 'https://www.notion.com/product/ai'),
    _AiService('Zapier', 'إنتاجية', 'ربط التطبيقات وأتمتة سير العمل', 'https://zapier.com'),
    _AiService('n8n', 'إنتاجية', 'أتمتة مرنة وربط الخدمات', 'https://n8n.io'),
  ];

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openService(_AiService service) async {
    final opened = await launchUrl(Uri.parse(service.url), mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر فتح الموقع. اتأكد من النت.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchController.text.trim().toLowerCase();
    final filtered = _services.where((service) {
      final matchesCategory = _category == 'الكل' || service.category == _category;
      final matchesSearch = query.isEmpty ||
          service.name.toLowerCase().contains(query) ||
          service.description.toLowerCase().contains(query);
      return matchesCategory && matchesSearch;
    }).toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('مكتبة الذكاء الاصطناعي')),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: TextField(
                controller: _searchController,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'ابحث عن موقع أو خدمة...',
                ),
              ),
            ),
            SizedBox(
              height: 46,
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                scrollDirection: Axis.horizontal,
                children: _categories.map((category) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    label: Text(category),
                    selected: _category == category,
                    onSelected: (_) => setState(() => _category = category),
                  ),
                )).toList(),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                'دي روابط لمواقع خارجية، ما تكامل مباشر مع حسابك.',
                style: TextStyle(color: _muted, fontSize: 11, height: 1.5),
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? const Center(child: Text('ما لقينا خدمة مطابقة للبحث.'))
                  : ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final service = filtered[index];
                        return Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: _accent.withValues(alpha: .14),
                              child: const Icon(Icons.auto_awesome, color: _accent),
                            ),
                            title: Text(service.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text(
                              '${service.category} • ${service.description}',
                              style: TextStyle(color: _muted, height: 1.5, fontSize: 11),
                            ),
                            trailing: Icon(Icons.open_in_new, size: 18, color: _muted),
                            onTap: () => _openService(service),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
