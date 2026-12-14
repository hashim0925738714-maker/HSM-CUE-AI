import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

const String _apiBaseUrl = String.fromEnvironment('HSM_API_BASE_URL', defaultValue: '');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const HsmCueApp());
}

class HsmCueApp extends StatelessWidget {
  const HsmCueApp({super.key});

  @override
  Widget build(BuildContext context) {
    const background = Color(0xFF08111D);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'HSM CUE AI',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: background,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFD6B36A),
          brightness: Brightness.dark,
          surface: const Color(0xFF111D2B),
        ),
        fontFamily: 'Roboto',
        appBarTheme: const AppBarTheme(
          backgroundColor: background,
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFF142235),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide.none,
          ),
        ),
      ),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  final List<_Agent> _agents = [
    _Agent('المساعد الشخصي', 'تنظيم المهام والإجابة عن الأسئلة', true, true),
    _Agent('مدير البريد', 'فرز الرسائل وصياغة الردود', false, true),
    _Agent('منسق المواعيد', 'تنظيم جدولك والتذكيرات', false, true),
  ];
  final _controller = TextEditingController();
  bool _sending = false;
  bool _providersLoading = true;
  List<Map<String, String>> _providers = [];
  String? _selectedProviderId;
  final List<String> _messages = [
    'مرحباً! أنا HSM CUE AI، مساعدك الشخصي. كيف أقدر أساعدك اليوم؟',
  ];

  final List<_Task> _tasks = [
    _Task('راجع البريد الإلكتروني', 'افتح صندوق الوارد وراجع الرسائل المهمة', false),
    _Task('رتّب مهام اليوم', 'حدد أولوياتك وخطوات التنفيذ', true),
    _Task('جهّز ملخص اليوم', 'ملخص قصير للمهام والرسائل', false),
  ];

  @override
  void initState() {
    super.initState();
    _restoreLocalData();
    _loadProviders();
  }

  Future<void> _restoreLocalData() async {
    final prefs = await SharedPreferences.getInstance();
    final savedMessages = prefs.getStringList('hsm_cue_messages');
    final savedTasks = prefs.getStringList('hsm_cue_tasks');
    final savedAgents = prefs.getStringList('hsm_cue_agents');
    if (!mounted) return;
    setState(() {
      if (savedMessages != null && savedMessages.isNotEmpty) {
        _messages..clear()..addAll(savedMessages);
      }
      if (savedAgents != null) {
        _agents
          ..clear()
          ..addAll(savedAgents.map((item) {
            final data = jsonDecode(item) as Map<String, dynamic>;
            return _Agent(
              data['name'] as String? ?? 'وكيل جديد',
              data['goal'] as String? ?? '',
              data['enabled'] as bool? ?? false,
              data['approvalRequired'] as bool? ?? true,
            );
          }));
      }
      if (savedTasks != null) {
        _tasks
          ..clear()
          ..addAll(savedTasks.map((item) {
            final data = jsonDecode(item) as Map<String, dynamic>;
            return _Task(
              data['title'] as String? ?? '',
              data['description'] as String? ?? '',
              data['done'] as bool? ?? false,
            );
          }));
      }
    });
  }

  Future<void> _saveLocalData() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('hsm_cue_messages', _messages);
    await prefs.setStringList(
      'hsm_cue_agents',
      _agents.map((agent) => jsonEncode({
        'name': agent.name,
        'goal': agent.goal,
        'enabled': agent.enabled,
        'approvalRequired': agent.approvalRequired,
      })).toList(),
    );
    await prefs.setStringList(
      'hsm_cue_tasks',
      _tasks.map((task) => jsonEncode({
        'title': task.title,
        'description': task.description,
        'done': task.done,
      })).toList(),
    );
  }

  void _addTask() {
    final titleController = TextEditingController();
    final descriptionController = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('مهمة جديدة'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: titleController, decoration: const InputDecoration(labelText: 'عنوان المهمة')),
            const SizedBox(height: 10),
            TextField(controller: descriptionController, decoration: const InputDecoration(labelText: 'وصف مختصر')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () {
              final title = titleController.text.trim();
              if (title.isEmpty) return;
              setState(() => _tasks.add(_Task(title, descriptionController.text.trim(), false)));
              _saveLocalData();
              Navigator.pop(dialogContext);
            },
            child: const Text('حفظ'),
          ),
        ],
      ),
    ).then((_) {
      titleController.dispose();
      descriptionController.dispose();
    });
  }

  Future<void> _loadProviders() async {
    if (_apiBaseUrl.isEmpty) {
      if (mounted) setState(() => _providersLoading = false);
      return;
    }
    try {
      final baseUrl = _apiBaseUrl.replaceFirst(RegExp(r'/+
    final value = _controller.text.trim();
    if (value.isEmpty || _sending) return;
    if (_apiBaseUrl.isEmpty) {
      _showInfo(
        'إعداد الاتصال',
        'لم يتم تحديد عنوان الخادم بعد. شغّل التطبيق مع --dart-define=HSM_API_BASE_URL=https://عنوان-الخادم',
      );
      return;
    }

    setState(() {
      _messages.add(value);
      _sending = true;
      _controller.clear();
    });
    await _saveLocalData();

    try {
      final baseUrl = _apiBaseUrl.replaceFirst(RegExp(r'/+$'), '');
      final response = await http
          .post(
            Uri.parse('$baseUrl/v1/chat'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'message': value,
              'language': 'ar',
              if (_selectedProviderId != null) 'provider_id': _selectedProviderId,
            }),
          )
          .timeout(const Duration(seconds: 50));

      final Map<String, dynamic> data =
          jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        final reply = data['reply'] as String? ?? 'وصل رد غير مكتمل من الخادم.';
        if (mounted) setState(() => _messages.add(reply));
      } else {
        final detail = data['detail'] as String? ??
            'تعذر إكمال الطلب. رمز الحالة: ${response.statusCode}';
        if (mounted) setState(() => _messages.add('تعذر الرد: $detail'));
      }
    } catch (_) {
      if (mounted) {
        setState(() => _messages.add(
          'تعذر الاتصال بالخادم. تحقق من الإنترنت وعنوان الخادم ثم حاول مجدداً.',
        ));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
      await _saveLocalData();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _assistantPage(),
      _tasksPage(),
      _toolsPage(),
      _agentsPage(),
      _profilePage(),
    ];
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFFD6B36A).withValues(alpha: .15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.auto_awesome, color: Color(0xFFD6B36A)),
              ),
              const SizedBox(width: 10),
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('HSM CUE AI', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  Text('مساعدك الشخصي الذكي', style: TextStyle(fontSize: 11, color: Colors.white60)),
                ],
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'الإشعارات',
              onPressed: () => _showInfo('الإشعارات', 'سيتم تفعيل التذكيرات والإشعارات في مرحلة الخدمات.'),
              icon: const Icon(Icons.notifications_none),
            ),
          ],
        ),
        body: SafeArea(child: pages[_tab]),
        bottomNavigationBar: NavigationBar(
          backgroundColor: const Color(0xFF101B29),
          indicatorColor: const Color(0xFFD6B36A).withValues(alpha: .18),
          selectedIndex: _tab,
          onDestinationSelected: (value) => setState(() => _tab = value),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.chat_bubble_outline), selectedIcon: Icon(Icons.chat), label: 'المساعد'),
            NavigationDestination(icon: Icon(Icons.check_circle_outline), selectedIcon: Icon(Icons.check_circle), label: 'المهام'),
            NavigationDestination(icon: Icon(Icons.grid_view_outlined), selectedIcon: Icon(Icons.grid_view), label: 'الأدوات'),
            NavigationDestination(icon: Icon(Icons.smart_toy_outlined), selectedIcon: Icon(Icons.smart_toy), label: 'الوكلاء'),
            NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'حسابي'),
          ],
        ),
      ),
    );
  }

  Widget _assistantPage() {
    return Column(
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF172B40), Color(0xFF111D2B)],
            ),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0xFFD6B36A).withValues(alpha: .25)),
          ),
          child: const Row(
            children: [
              Icon(Icons.bolt, color: Color(0xFFD6B36A), size: 28),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('مساحة العمل الذكية', style: TextStyle(fontWeight: FontWeight.bold)),
                    SizedBox(height: 3),
                    Text('اكتب أمراً أو اختر إحدى المهام السريعة', style: TextStyle(color: Colors.white60, fontSize: 12)),
                  ],
                ),
              ),
              _StatusPill(),
            ],
          ),
        ),
        SizedBox(
          height: 112,
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            scrollDirection: Axis.horizontal,
            children: const [
              _IdentityCard(icon: Icons.phone_in_talk_outlined, title: 'Phone', subtitle: 'هوية الاتصال'),
              _IdentityCard(icon: Icons.account_balance_wallet_outlined, title: 'Wallet', subtitle: 'هوية المدفوعات'),
              _IdentityCard(icon: Icons.computer_outlined, title: 'Computer', subtitle: 'مساحة العمل'),
              _IdentityCard(icon: Icons.mail_outline, title: 'Mail', subtitle: 'هوية البريد'),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (_providersLoading || _providers.isNotEmpty || _apiBaseUrl.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: _providersLoading
                ? const Align(
                    alignment: Alignment.centerRight,
                    child: Text('جاري تحميل مزوّدات الذكاء الاصطناعي...', style: TextStyle(color: Colors.white54, fontSize: 11)),
                  )
                : _providers.isEmpty
                    ? const Align(
                        alignment: Alignment.centerRight,
                        child: Text('لا توجد مزوّدات مهيأة على الخادم حالياً.', style: TextStyle(color: Colors.white54, fontSize: 11)),
                      )
                    : DropdownButtonFormField<String>(
                        value: _selectedProviderId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'مزود الذكاء الاصطناعي',
                          prefixIcon: Icon(Icons.hub_outlined),
                          contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        ),
                        items: _providers.map((provider) {
                          final model = provider['model'] ?? '';
                          final label = provider['label'] ?? provider['id'] ?? '';
                          return DropdownMenuItem<String>(
                            value: provider['id'],
                            child: Text(
                              model.isEmpty ? label : '$label — $model',
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }).toList(),
                        onChanged: _sending
                            ? null
                            : (value) => setState(() => _selectedProviderId = value),
                      ),
          ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: _messages.length,
            itemBuilder: (context, index) {
              final isUser = index.isOdd;
              return Align(
                alignment: isUser ? Alignment.centerLeft : Alignment.centerRight,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 310),
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: isUser ? const Color(0xFF263A50) : const Color(0xFF142235),
                    borderRadius: BorderRadius.circular(17),
                    border: Border.all(color: Colors.white.withValues(alpha: .05)),
                  ),
                  child: Text(_messages[index], style: const TextStyle(height: 1.5)),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
          child: Row(
            children: [
              IconButton.filledTonal(
                onPressed: () => _showInfo('الصوت', 'سيتم ربط تحويل الكلام إلى نص والنطق الصوتي في المرحلة التالية.'),
                icon: const Icon(Icons.mic_none),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _controller,
                  minLines: 1,
                  maxLines: 4,
                  onSubmitted: (_) => _sendMessage(),
                  enabled: !_sending,
                  decoration: const InputDecoration(
                    hintText: 'اكتب أمرك هنا...',
                    contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: const Color(0xFFD6B36A), foregroundColor: const Color(0xFF101820)),
                onPressed: _sending ? null : _sendMessage,
                icon: _sending
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.arrow_upward),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tasksPage() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('مهامك', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        const Text('نظّم يومك وتابع إنجازك', style: TextStyle(color: Colors.white60)),
        const SizedBox(height: 18),
        ..._tasks.asMap().entries.map((entry) {
          final task = entry.value;
          return Card(
            color: const Color(0xFF142235),
            margin: const EdgeInsets.only(bottom: 10),
            child: CheckboxListTile(
              value: task.done,
              activeColor: const Color(0xFFD6B36A),
              onChanged: (value) {
                setState(() => task.done = value ?? false);
                _saveLocalData();
              },
              title: Text(task.title, style: TextStyle(decoration: task.done ? TextDecoration.lineThrough : null)),
              subtitle: Text(task.description, style: const TextStyle(color: Colors.white60)),
              controlAffinity: ListTileControlAffinity.leading,
            ),
          );
        }),
        OutlinedButton.icon(
          onPressed: _addTask,
          icon: const Icon(Icons.add),
          label: const Text('إضافة مهمة'),
        ),
      ],
    );
  }

  Widget _toolsPage() {
    final tools = [
      (Icons.phone_in_talk_outlined, 'Phone — الهاتف', 'هوية مستقلة للاتصال والرسائل بعد ربط مزود مدعوم'),
      (Icons.account_balance_wallet_outlined, 'Wallet — المحفظة', 'إدارة مدفوعات بصلاحيات وموافقات واضحة'),
      (Icons.computer_outlined, 'Computer — الكمبيوتر', 'مساحة عمل لتنفيذ المهام والأدوات'),
      (Icons.mail_outline, 'Mail — البريد', 'إدارة البريد بعد ربط حسابك ومنح الإذن'),
      (Icons.calendar_month_outlined, 'المواعيد', 'تنظيم الأحداث والتذكيرات'),
      (Icons.mic_none, 'المساعد الصوتي', 'التحدث والاستماع'),
      (Icons.search, 'البحث الذكي', 'جمع المعلومات وتلخيصها'),
      (Icons.account_tree_outlined, 'الأتمتة', 'سير عمل بموافقتك'),
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('مركز الأدوات', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        Card(
          color: const Color(0xFF172B40),
          child: ListTile(
            leading: const Icon(Icons.hub_outlined, color: Color(0xFFD6B36A), size: 30),
            title: const Text('مكتبة مواقع الذكاء الاصطناعي', style: TextStyle(fontWeight: FontWeight.bold)),
            subtitle: const Text('استكشف أدوات المحادثة والصور والفيديو والبرمجة', style: TextStyle(color: Colors.white60)),
            trailing: const Icon(Icons.arrow_forward_ios, size: 16),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const _AiDirectoryScreen())),
          ),
        ),
        const SizedBox(height: 10),
        ...tools.map((tool) => Card(
          color: const Color(0xFF142235),
          child: ListTile(
            leading: Icon(tool.$1, color: const Color(0xFFD6B36A)),
            title: Text(tool.$2),
            subtitle: Text(tool.$3, style: const TextStyle(color: Colors.white60)),
            trailing: const Icon(Icons.chevron_left),
            onTap: () => _showInfo(tool.$2, 'هذه الوحدة ضمن خارطة التنفيذ، وسيتم تفعيلها بعد إعداد الاتصال والصلاحيات المطلوبة.'),
          ),
        )),
      ],
    );
  }

  void _addAgent() {
    final nameController = TextEditingController();
    final goalController = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إنشاء وكيل جديد'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameController, decoration: const InputDecoration(labelText: 'اسم الوكيل')),
            const SizedBox(height: 10),
            TextField(controller: goalController, minLines: 2, maxLines: 3, decoration: const InputDecoration(labelText: 'مهمة الوكيل')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () {
              final name = nameController.text.trim();
              final goal = goalController.text.trim();
              if (name.isEmpty || goal.isEmpty) return;
              setState(() => _agents.add(_Agent(name, goal, false, true)));
              _saveLocalData();
              Navigator.pop(dialogContext);
            },
            child: const Text('إنشاء'),
          ),
        ],
      ),
    ).then((_) {
      nameController.dispose();
      goalController.dispose();
    });
  }

  Widget _agentsPage() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('وكلاؤك الذكيون', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        const Text('أنشئ وكلاء بمهام واضحة وتحكم في تشغيلهم وصلاحياتهم.', style: TextStyle(color: Colors.white60)),
        const SizedBox(height: 14),
        ..._agents.asMap().entries.map((entry) {
          final agent = entry.value;
          return Card(
            color: const Color(0xFF142235),
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const CircleAvatar(
                        backgroundColor: Color(0xFF263A50),
                        child: Icon(Icons.smart_toy_outlined, color: Color(0xFFD6B36A)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text(agent.name, style: const TextStyle(fontWeight: FontWeight.bold))),
                      Switch(
                        value: agent.enabled,
                        activeColor: const Color(0xFFD6B36A),
                        onChanged: (value) {
                          setState(() => agent.enabled = value);
                          _saveLocalData();
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(agent.goal, style: const TextStyle(color: Colors.white70)),
                  const Divider(height: 20),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: agent.approvalRequired,
                    activeColor: const Color(0xFFD6B36A),
                    title: const Text('طلب موافقتي قبل الإجراءات الحساسة', style: TextStyle(fontSize: 13)),
                    subtitle: const Text('مثل إرسال الرسائل أو الدفع أو حذف البيانات', style: TextStyle(fontSize: 11, color: Colors.white54)),
                    onChanged: (value) {
                      setState(() => agent.approvalRequired = value);
                      _saveLocalData();
                    },
                  ),
                  if (entry.key >= 3)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () {
                          setState(() => _agents.removeAt(entry.key));
                          _saveLocalData();
                        },
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: const Text('حذف الوكيل'),
                      ),
                    ),
                ],
              ),
            ),
          );
        }),
        OutlinedButton.icon(onPressed: _addAgent, icon: const Icon(Icons.add), label: const Text('إنشاء وكيل جديد')),
        const SizedBox(height: 8),
        const Text('تنبيه: إدارة الوكلاء وحفظ إعداداتهم محلياً تعمل الآن. تنفيذ المهام عبر خدمات خارجية يحتاج ربط الأدوات والخادم لاحقاً.', style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.5)),
      ],
    );
  }

  Widget _profilePage() {
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        const CircleAvatar(
          radius: 38,
          backgroundColor: Color(0xFF263A50),
          child: Icon(Icons.person, size: 40, color: Color(0xFFD6B36A)),
        ),
        const SizedBox(height: 12),
        const Center(child: Text('حساب HSM', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold))),
        const Center(child: Text('الإعدادات والخصوصية', style: TextStyle(color: Colors.white60))),
        const SizedBox(height: 22),
        _settingTile(Icons.language, 'اللغة', 'العربية'),
        _settingTile(Icons.palette_outlined, 'المظهر', 'داكن'),
        _settingTile(Icons.security, 'الأمان والصلاحيات', 'إدارة الموافقات'),
        _settingTile(Icons.storage_outlined, 'الذاكرة والبيانات', 'التحكم في بياناتك'),
        _settingTile(Icons.info_outline, 'حول التطبيق', 'HSM CUE AI — إصدار تجريبي 0.1.0'),
      ],
    );
  }

  Widget _settingTile(IconData icon, String title, String subtitle) {
    return Card(
      color: const Color(0xFF142235),
      child: ListTile(
        leading: Icon(icon, color: const Color(0xFFD6B36A)),
        title: Text(title),
        subtitle: Text(subtitle, style: const TextStyle(color: Colors.white60)),
        trailing: const Icon(Icons.chevron_left),
        onTap: () => _showInfo(title, subtitle),
      ),
    );
  }

  void _showInfo(String title, String message) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('حسناً'))],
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
    final uri = Uri.parse(service.url);
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر فتح الموقع. تحقق من اتصال الإنترنت.')),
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
                'هذه روابط لمواقع خارجية. فتح الموقع لا يعني أن حسابك مرتبط أو أن التكامل البرمجي متاح.',
                style: TextStyle(color: Colors.white54, fontSize: 11, height: 1.5),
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
                          color: const Color(0xFF142235),
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: const Color(0xFFD6B36A).withValues(alpha: .14),
                              child: const Icon(Icons.auto_awesome, color: Color(0xFFD6B36A)),
                            ),
                            title: Text(service.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text(
                              '${service.category} • ${service.description}\nموقع خارجي — ليس تكاملاً مباشراً',
                              style: const TextStyle(color: Colors.white60, height: 1.5, fontSize: 11),
                            ),
                            isThreeLine: true,
                            trailing: const Icon(Icons.open_in_new, size: 18),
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

class _IdentityCard extends StatelessWidget {
  const _IdentityCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 142,
      margin: const EdgeInsets.only(left: 9),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF142235),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: const Color(0xFFD6B36A).withValues(alpha: .20)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: const Color(0xFFD6B36A), size: 22),
          const SizedBox(height: 7),
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 10)),
        ],
      ),
    );
  }
}

class _Agent {
  _Agent(this.name, this.goal, this.enabled, this.approvalRequired);
  final String name;
  final String goal;
  bool enabled;
  bool approvalRequired;
}

class _Task {
  _Task(this.title, this.description, this.done);
  final String title;
  final String description;
  bool done;
}

class _StatusPill extends StatelessWidget {
  const _StatusPill();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFFD6B36A).withValues(alpha: .13),
        borderRadius: BorderRadius.circular(30),
      ),
      child: const Text('تجريبي', style: TextStyle(color: Color(0xFFD6B36A), fontSize: 10)),
    );
  }
}
), '');
      final response = await http
          .get(Uri.parse('$baseUrl/v1/providers'))
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) {
        throw const FormatException('Providers unavailable');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final rawProviders = data['providers'];
      final providers = rawProviders is List
          ? rawProviders.whereType<Map<String, dynamic>>().map((item) {
              return <String, String>{
                'id': item['id']?.toString() ?? '',
                'label': item['label']?.toString() ?? item['id']?.toString() ?? '',
                'model': item['model']?.toString() ?? '',
              };
            }).where((item) => item['id']!.isNotEmpty).toList()
          : <Map<String, String>>[];
      if (!mounted) return;
      setState(() {
        _providers = providers;
        if (_selectedProviderId == null ||
            !providers.any((item) => item['id'] == _selectedProviderId)) {
          _selectedProviderId = providers.isEmpty ? null : providers.first['id'];
        }
        _providersLoading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _providers = [];
          _selectedProviderId = null;
          _providersLoading = false;
        });
      }
    }
  }

  Future<void> _sendMessage() async {
    final value = _controller.text.trim();
    if (value.isEmpty || _sending) return;
    if (_apiBaseUrl.isEmpty) {
      _showInfo(
        'إعداد الاتصال',
        'لم يتم تحديد عنوان الخادم بعد. شغّل التطبيق مع --dart-define=HSM_API_BASE_URL=https://عنوان-الخادم',
      );
      return;
    }

    setState(() {
      _messages.add(value);
      _sending = true;
      _controller.clear();
    });
    await _saveLocalData();

    try {
      final baseUrl = _apiBaseUrl.replaceFirst(RegExp(r'/+$'), '');
      final response = await http
          .post(
            Uri.parse('$baseUrl/v1/chat'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'message': value, 'language': 'ar'}),
          )
          .timeout(const Duration(seconds: 50));

      final Map<String, dynamic> data =
          jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200) {
        final reply = data['reply'] as String? ?? 'وصل رد غير مكتمل من الخادم.';
        if (mounted) setState(() => _messages.add(reply));
      } else {
        final detail = data['detail'] as String? ??
            'تعذر إكمال الطلب. رمز الحالة: ${response.statusCode}';
        if (mounted) setState(() => _messages.add('تعذر الرد: $detail'));
      }
    } catch (_) {
      if (mounted) {
        setState(() => _messages.add(
          'تعذر الاتصال بالخادم. تحقق من الإنترنت وعنوان الخادم ثم حاول مجدداً.',
        ));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
      await _saveLocalData();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _assistantPage(),
      _tasksPage(),
      _toolsPage(),
      _agentsPage(),
      _profilePage(),
    ];
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFFD6B36A).withValues(alpha: .15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.auto_awesome, color: Color(0xFFD6B36A)),
              ),
              const SizedBox(width: 10),
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('HSM CUE AI', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  Text('مساعدك الشخصي الذكي', style: TextStyle(fontSize: 11, color: Colors.white60)),
                ],
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'الإشعارات',
              onPressed: () => _showInfo('الإشعارات', 'سيتم تفعيل التذكيرات والإشعارات في مرحلة الخدمات.'),
              icon: const Icon(Icons.notifications_none),
            ),
          ],
        ),
        body: SafeArea(child: pages[_tab]),
        bottomNavigationBar: NavigationBar(
          backgroundColor: const Color(0xFF101B29),
          indicatorColor: const Color(0xFFD6B36A).withValues(alpha: .18),
          selectedIndex: _tab,
          onDestinationSelected: (value) => setState(() => _tab = value),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.chat_bubble_outline), selectedIcon: Icon(Icons.chat), label: 'المساعد'),
            NavigationDestination(icon: Icon(Icons.check_circle_outline), selectedIcon: Icon(Icons.check_circle), label: 'المهام'),
            NavigationDestination(icon: Icon(Icons.grid_view_outlined), selectedIcon: Icon(Icons.grid_view), label: 'الأدوات'),
            NavigationDestination(icon: Icon(Icons.smart_toy_outlined), selectedIcon: Icon(Icons.smart_toy), label: 'الوكلاء'),
            NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'حسابي'),
          ],
        ),
      ),
    );
  }

  Widget _assistantPage() {
    return Column(
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF172B40), Color(0xFF111D2B)],
            ),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0xFFD6B36A).withValues(alpha: .25)),
          ),
          child: const Row(
            children: [
              Icon(Icons.bolt, color: Color(0xFFD6B36A), size: 28),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('مساحة العمل الذكية', style: TextStyle(fontWeight: FontWeight.bold)),
                    SizedBox(height: 3),
                    Text('اكتب أمراً أو اختر إحدى المهام السريعة', style: TextStyle(color: Colors.white60, fontSize: 12)),
                  ],
                ),
              ),
              _StatusPill(),
            ],
          ),
        ),
        SizedBox(
          height: 112,
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            scrollDirection: Axis.horizontal,
            children: const [
              _IdentityCard(icon: Icons.phone_in_talk_outlined, title: 'Phone', subtitle: 'هوية الاتصال'),
              _IdentityCard(icon: Icons.account_balance_wallet_outlined, title: 'Wallet', subtitle: 'هوية المدفوعات'),
              _IdentityCard(icon: Icons.computer_outlined, title: 'Computer', subtitle: 'مساحة العمل'),
              _IdentityCard(icon: Icons.mail_outline, title: 'Mail', subtitle: 'هوية البريد'),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: _messages.length,
            itemBuilder: (context, index) {
              final isUser = index.isOdd;
              return Align(
                alignment: isUser ? Alignment.centerLeft : Alignment.centerRight,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 310),
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: isUser ? const Color(0xFF263A50) : const Color(0xFF142235),
                    borderRadius: BorderRadius.circular(17),
                    border: Border.all(color: Colors.white.withValues(alpha: .05)),
                  ),
                  child: Text(_messages[index], style: const TextStyle(height: 1.5)),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
          child: Row(
            children: [
              IconButton.filledTonal(
                onPressed: () => _showInfo('الصوت', 'سيتم ربط تحويل الكلام إلى نص والنطق الصوتي في المرحلة التالية.'),
                icon: const Icon(Icons.mic_none),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _controller,
                  minLines: 1,
                  maxLines: 4,
                  onSubmitted: (_) => _sendMessage(),
                  enabled: !_sending,
                  decoration: const InputDecoration(
                    hintText: 'اكتب أمرك هنا...',
                    contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: const Color(0xFFD6B36A), foregroundColor: const Color(0xFF101820)),
                onPressed: _sending ? null : _sendMessage,
                icon: _sending
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.arrow_upward),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tasksPage() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('مهامك', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        const Text('نظّم يومك وتابع إنجازك', style: TextStyle(color: Colors.white60)),
        const SizedBox(height: 18),
        ..._tasks.asMap().entries.map((entry) {
          final task = entry.value;
          return Card(
            color: const Color(0xFF142235),
            margin: const EdgeInsets.only(bottom: 10),
            child: CheckboxListTile(
              value: task.done,
              activeColor: const Color(0xFFD6B36A),
              onChanged: (value) {
                setState(() => task.done = value ?? false);
                _saveLocalData();
              },
              title: Text(task.title, style: TextStyle(decoration: task.done ? TextDecoration.lineThrough : null)),
              subtitle: Text(task.description, style: const TextStyle(color: Colors.white60)),
              controlAffinity: ListTileControlAffinity.leading,
            ),
          );
        }),
        OutlinedButton.icon(
          onPressed: _addTask,
          icon: const Icon(Icons.add),
          label: const Text('إضافة مهمة'),
        ),
      ],
    );
  }

  Widget _toolsPage() {
    final tools = [
      (Icons.phone_in_talk_outlined, 'Phone — الهاتف', 'هوية مستقلة للاتصال والرسائل بعد ربط مزود مدعوم'),
      (Icons.account_balance_wallet_outlined, 'Wallet — المحفظة', 'إدارة مدفوعات بصلاحيات وموافقات واضحة'),
      (Icons.computer_outlined, 'Computer — الكمبيوتر', 'مساحة عمل لتنفيذ المهام والأدوات'),
      (Icons.mail_outline, 'Mail — البريد', 'إدارة البريد بعد ربط حسابك ومنح الإذن'),
      (Icons.calendar_month_outlined, 'المواعيد', 'تنظيم الأحداث والتذكيرات'),
      (Icons.mic_none, 'المساعد الصوتي', 'التحدث والاستماع'),
      (Icons.search, 'البحث الذكي', 'جمع المعلومات وتلخيصها'),
      (Icons.account_tree_outlined, 'الأتمتة', 'سير عمل بموافقتك'),
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('مركز الأدوات', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        Card(
          color: const Color(0xFF172B40),
          child: ListTile(
            leading: const Icon(Icons.hub_outlined, color: Color(0xFFD6B36A), size: 30),
            title: const Text('مكتبة مواقع الذكاء الاصطناعي', style: TextStyle(fontWeight: FontWeight.bold)),
            subtitle: const Text('استكشف أدوات المحادثة والصور والفيديو والبرمجة', style: TextStyle(color: Colors.white60)),
            trailing: const Icon(Icons.arrow_forward_ios, size: 16),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const _AiDirectoryScreen())),
          ),
        ),
        const SizedBox(height: 10),
        ...tools.map((tool) => Card(
          color: const Color(0xFF142235),
          child: ListTile(
            leading: Icon(tool.$1, color: const Color(0xFFD6B36A)),
            title: Text(tool.$2),
            subtitle: Text(tool.$3, style: const TextStyle(color: Colors.white60)),
            trailing: const Icon(Icons.chevron_left),
            onTap: () => _showInfo(tool.$2, 'هذه الوحدة ضمن خارطة التنفيذ، وسيتم تفعيلها بعد إعداد الاتصال والصلاحيات المطلوبة.'),
          ),
        )),
      ],
    );
  }

  void _addAgent() {
    final nameController = TextEditingController();
    final goalController = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إنشاء وكيل جديد'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameController, decoration: const InputDecoration(labelText: 'اسم الوكيل')),
            const SizedBox(height: 10),
            TextField(controller: goalController, minLines: 2, maxLines: 3, decoration: const InputDecoration(labelText: 'مهمة الوكيل')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () {
              final name = nameController.text.trim();
              final goal = goalController.text.trim();
              if (name.isEmpty || goal.isEmpty) return;
              setState(() => _agents.add(_Agent(name, goal, false, true)));
              _saveLocalData();
              Navigator.pop(dialogContext);
            },
            child: const Text('إنشاء'),
          ),
        ],
      ),
    ).then((_) {
      nameController.dispose();
      goalController.dispose();
    });
  }

  Widget _agentsPage() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('وكلاؤك الذكيون', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        const Text('أنشئ وكلاء بمهام واضحة وتحكم في تشغيلهم وصلاحياتهم.', style: TextStyle(color: Colors.white60)),
        const SizedBox(height: 14),
        ..._agents.asMap().entries.map((entry) {
          final agent = entry.value;
          return Card(
            color: const Color(0xFF142235),
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const CircleAvatar(
                        backgroundColor: Color(0xFF263A50),
                        child: Icon(Icons.smart_toy_outlined, color: Color(0xFFD6B36A)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text(agent.name, style: const TextStyle(fontWeight: FontWeight.bold))),
                      Switch(
                        value: agent.enabled,
                        activeColor: const Color(0xFFD6B36A),
                        onChanged: (value) {
                          setState(() => agent.enabled = value);
                          _saveLocalData();
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(agent.goal, style: const TextStyle(color: Colors.white70)),
                  const Divider(height: 20),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: agent.approvalRequired,
                    activeColor: const Color(0xFFD6B36A),
                    title: const Text('طلب موافقتي قبل الإجراءات الحساسة', style: TextStyle(fontSize: 13)),
                    subtitle: const Text('مثل إرسال الرسائل أو الدفع أو حذف البيانات', style: TextStyle(fontSize: 11, color: Colors.white54)),
                    onChanged: (value) {
                      setState(() => agent.approvalRequired = value);
                      _saveLocalData();
                    },
                  ),
                  if (entry.key >= 3)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () {
                          setState(() => _agents.removeAt(entry.key));
                          _saveLocalData();
                        },
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: const Text('حذف الوكيل'),
                      ),
                    ),
                ],
              ),
            ),
          );
        }),
        OutlinedButton.icon(onPressed: _addAgent, icon: const Icon(Icons.add), label: const Text('إنشاء وكيل جديد')),
        const SizedBox(height: 8),
        const Text('تنبيه: إدارة الوكلاء وحفظ إعداداتهم محلياً تعمل الآن. تنفيذ المهام عبر خدمات خارجية يحتاج ربط الأدوات والخادم لاحقاً.', style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.5)),
      ],
    );
  }

  Widget _profilePage() {
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        const CircleAvatar(
          radius: 38,
          backgroundColor: Color(0xFF263A50),
          child: Icon(Icons.person, size: 40, color: Color(0xFFD6B36A)),
        ),
        const SizedBox(height: 12),
        const Center(child: Text('حساب HSM', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold))),
        const Center(child: Text('الإعدادات والخصوصية', style: TextStyle(color: Colors.white60))),
        const SizedBox(height: 22),
        _settingTile(Icons.language, 'اللغة', 'العربية'),
        _settingTile(Icons.palette_outlined, 'المظهر', 'داكن'),
        _settingTile(Icons.security, 'الأمان والصلاحيات', 'إدارة الموافقات'),
        _settingTile(Icons.storage_outlined, 'الذاكرة والبيانات', 'التحكم في بياناتك'),
        _settingTile(Icons.info_outline, 'حول التطبيق', 'HSM CUE AI — إصدار تجريبي 0.1.0'),
      ],
    );
  }

  Widget _settingTile(IconData icon, String title, String subtitle) {
    return Card(
      color: const Color(0xFF142235),
      child: ListTile(
        leading: Icon(icon, color: const Color(0xFFD6B36A)),
        title: Text(title),
        subtitle: Text(subtitle, style: const TextStyle(color: Colors.white60)),
        trailing: const Icon(Icons.chevron_left),
        onTap: () => _showInfo(title, subtitle),
      ),
    );
  }

  void _showInfo(String title, String message) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('حسناً'))],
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
    final uri = Uri.parse(service.url);
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر فتح الموقع. تحقق من اتصال الإنترنت.')),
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
                'هذه روابط لمواقع خارجية. فتح الموقع لا يعني أن حسابك مرتبط أو أن التكامل البرمجي متاح.',
                style: TextStyle(color: Colors.white54, fontSize: 11, height: 1.5),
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
                          color: const Color(0xFF142235),
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: const Color(0xFFD6B36A).withValues(alpha: .14),
                              child: const Icon(Icons.auto_awesome, color: Color(0xFFD6B36A)),
                            ),
                            title: Text(service.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text(
                              '${service.category} • ${service.description}\nموقع خارجي — ليس تكاملاً مباشراً',
                              style: const TextStyle(color: Colors.white60, height: 1.5, fontSize: 11),
                            ),
                            isThreeLine: true,
                            trailing: const Icon(Icons.open_in_new, size: 18),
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

class _IdentityCard extends StatelessWidget {
  const _IdentityCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 142,
      margin: const EdgeInsets.only(left: 9),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF142235),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: const Color(0xFFD6B36A).withValues(alpha: .20)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: const Color(0xFFD6B36A), size: 22),
          const SizedBox(height: 7),
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 10)),
        ],
      ),
    );
  }
}

class _Agent {
  _Agent(this.name, this.goal, this.enabled, this.approvalRequired);
  final String name;
  final String goal;
  bool enabled;
  bool approvalRequired;
}

class _Task {
  _Task(this.title, this.description, this.done);
  final String title;
  final String description;
  bool done;
}

class _StatusPill extends StatelessWidget {
  const _StatusPill();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFFD6B36A).withValues(alpha: .13),
        borderRadius: BorderRadius.circular(30),
      ),
      child: const Text('تجريبي', style: TextStyle(color: Color(0xFFD6B36A), fontSize: 10)),
    );
  }
}
