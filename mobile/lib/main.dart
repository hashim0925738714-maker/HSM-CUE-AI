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
const Color _bg = Color(0xFF0B0F14);
const Color _surface = Color(0xFF151B23);
const Color _surface2 = Color(0xFF1C242F);
const Color _accent = Color(0xFF00E07A);
const Color _muted = Color(0xFF9AA7B4);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const HsmCueApp());
}

class HsmCueApp extends StatelessWidget {
  const HsmCueApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'HSM CUE AI',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: _bg,
        colorScheme: ColorScheme.fromSeed(
          seedColor: _accent,
          brightness: Brightness.dark,
          surface: _surface,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: _bg,
          foregroundColor: Colors.white,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
        drawerTheme: const DrawerThemeData(backgroundColor: Color(0xFF0E141B)),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: _surface2,
          hintStyle: const TextStyle(color: _muted),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide.none,
          ),
        ),
        cardTheme: CardThemeData(
          color: _surface,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        ),
      ),
      home: const HomeScreen(),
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

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0; // 0 chat, 1 agents, 2 tasks, 3 appointments, 4 tools, 5 profile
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
    _tts.setLanguage('ar');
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
                'language': 'ar',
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
    final pages = [_chatPage(), _agentsPage(), _tasksPage(), _apptsPage(), _toolsPage(), _profilePage()];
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
                      const Text('مساعدك الشخصي الذكي', style: TextStyle(fontSize: 11, color: _muted)),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            if (_tab == 0)
              IconButton(tooltip: 'محادثة جديدة', onPressed: _newChat, icon: const Icon(Icons.edit_square)),
            if (_tab >= 1 && _tab <= 3)
              IconButton(tooltip: 'تحديث', onPressed: _refreshLists, icon: const Icon(Icons.refresh)),
          ],
        ),
        drawer: _drawer(),
        body: SafeArea(child: pages[_tab]),
      ),
    );
  }

  static const _titles = ['المحادثة', 'الوكلاء الذكيون', 'مهامك', 'مواعيدك', 'مركز الأدوات', 'حسابي'];

  Widget _drawer() {
    final items = <(IconData, String, int)>[
      (Icons.chat_bubble_outline, 'المحادثة', 0),
      (Icons.smart_toy_outlined, 'الوكلاء الذكيون', 1),
      (Icons.check_circle_outline, 'مهامك', 2),
      (Icons.calendar_month_outlined, 'مواعيدك', 3),
      (Icons.grid_view_outlined, 'مركز الأدوات', 4),
      (Icons.person_outline, 'حسابي', 5),
    ];
    return Drawer(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 6),
              child: Text('HSM CUE AI', style: TextStyle(color: _accent, fontSize: 20, fontWeight: FontWeight.w900)),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 16),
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
                          color: _tab == item.$3 ? Colors.white : _muted,
                          fontWeight: _tab == item.$3 ? FontWeight.bold : FontWeight.normal)),
                  selected: _tab == item.$3,
                  selectedTileColor: _surface2,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  onTap: () {
                    Navigator.pop(context);
                    setState(() => _tab = item.$3);
                    if (item.$3 >= 1 && item.$3 <= 3) _refreshLists();
                  },
                )),
            const Spacer(),
            const Padding(
              padding: EdgeInsets.all(20),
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
        const Center(child: Text('كيف أقدر أساعدك اليوم؟', style: TextStyle(color: _muted, fontSize: 15))),
        const SizedBox(height: 28),
        ...suggestions.map((s) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  alignment: AlignmentDirectional.centerStart,
                  foregroundColor: Colors.white,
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
              Text(_agentName, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _muted)),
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
                icon: const Icon(Icons.copy_rounded, size: 16, color: _muted),
              ),
              IconButton(
                tooltip: 'اسمع الرد',
                visualDensity: VisualDensity.compact,
                onPressed: () => _speak(msg.text),
                icon: const Icon(Icons.volume_up_outlined, size: 18, color: _muted),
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

  // ---------- agents ----------
  Widget _agentsPage() {
    if (_loadingLists && _agents.isEmpty) return const Center(child: CircularProgressIndicator(color: _accent));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('اختار وكيل واتونس معاهو، أو اعمل وكيلك الخاص.', style: TextStyle(color: _muted)),
        const SizedBox(height: 14),
        ..._agents.map((agent) => Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: _accent.withValues(alpha: .14),
                  child: const Icon(Icons.smart_toy_outlined, color: _accent),
                ),
                title: Text(agent.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(agent.description, style: const TextStyle(color: _muted, height: 1.4)),
                trailing: agent.custom
                    ? IconButton(
                        tooltip: 'حذف',
                        icon: const Icon(Icons.delete_outline, color: _muted),
                        onPressed: () => _deleteAgent(agent),
                      )
                    : const Icon(Icons.chevron_left, color: _muted),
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
        const Text('مهامك محفوظة في الخادم ومرتبطة بجهازك.', style: TextStyle(color: _muted)),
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
                        color: task.done ? _muted : Colors.white)),
                secondary: IconButton(
                  tooltip: 'حذف',
                  icon: const Icon(Icons.delete_outline, color: _muted),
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
        const Text('مواعيدك محفوظة في الخادم. التذكير بالإشعارات جاي في مرحلة جاية.', style: TextStyle(color: _muted)),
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
                    style: const TextStyle(color: _muted, height: 1.4)),
                trailing: IconButton(
                  tooltip: 'حذف',
                  icon: const Icon(Icons.delete_outline, color: _muted),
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
      (Icons.smart_toy_outlined, 'الوكلاء الذكيون', 'مساعد شخصي، مدير بريد، منسق مواعيد', () => setState(() => _tab = 1)),
      (Icons.check_circle_outline, 'المهام', 'نظّم يومك وتابع إنجازك', () => setState(() => _tab = 2)),
      (Icons.calendar_month_outlined, 'المواعيد', 'مواعيدك وتذكيراتك', () => setState(() => _tab = 3)),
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
                subtitle: Text(tool.$3, style: const TextStyle(color: _muted)),
                trailing: const Icon(Icons.chevron_left, color: _muted),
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
        const CircleAvatar(radius: 36, backgroundColor: _surface2,
            child: Icon(Icons.person, size: 38, color: _accent)),
        const SizedBox(height: 12),
        const Center(child: Text('حساب HSM', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800))),
        const Center(child: Text('الإعدادات والخصوصية', style: TextStyle(color: _muted))),
        const SizedBox(height: 22),
        if (_providers.isNotEmpty)
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: DropdownButtonFormField<String>(
                value: _providerId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'مزود الذكاء الاصطناعي', filled: false, border: InputBorder.none),
                items: _providers.map((p) => DropdownMenuItem<String>(
                      value: p['id'],
                      child: Text((p['model'] ?? '').isEmpty ? (p['label'] ?? '') : '${p['label']} — ${p['model']}',
                          overflow: TextOverflow.ellipsis),
                    )).toList(),
                onChanged: (value) => setState(() => _providerId = value),
              ),
            ),
          ),
        _settingTile(Icons.language, 'اللغة', 'العربية (سوداني)'),
        _settingTile(Icons.palette_outlined, 'المظهر', 'داكن'),
        _settingTile(Icons.delete_sweep_outlined, 'مسح المحادثة', 'يمسح محادثة الجهاز دا بس', onTap: _newChat),
        _settingTile(Icons.info_outline, 'حول التطبيق', 'HSM CUE AI — واجهة محادثة جديدة'),
      ],
    );
  }

  Widget _settingTile(IconData icon, String title, String subtitle, {VoidCallback? onTap}) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: Icon(icon, color: _accent),
        title: Text(title),
        subtitle: Text(subtitle, style: const TextStyle(color: _muted)),
        trailing: const Icon(Icons.chevron_left, color: _muted),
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
                  decoration: const BoxDecoration(color: _muted, shape: BoxShape.circle),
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
                              style: const TextStyle(color: _muted, height: 1.5, fontSize: 11),
                            ),
                            trailing: const Icon(Icons.open_in_new, size: 18, color: _muted),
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
