import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const String kBuildTimeApiKey = String.fromEnvironment('GEMINI_API_KEY');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GyaanAiApp());
}

class GyaanAiApp extends StatelessWidget {
  const GyaanAiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ज्ञान AI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.blue,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const ChatScreen(),
    );
  }
}

class ChatMessage {
  final String text;
  final bool isUser;
  final bool isError;
  final String timeLabel;

  ChatMessage({
    required this.text,
    required this.isUser,
    required this.timeLabel,
    this.isError = false,
  });

  Map<String, dynamic> toJson() => {
        'text': text,
        'isUser': isUser,
        'isError': isError,
        'timeLabel': timeLabel,
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        text: json['text'] ?? '',
        isUser: json['isUser'] ?? false,
        isError: json['isError'] ?? false,
        timeLabel: json['timeLabel'] ?? '',
      );
}

class StorageService {
  static const _kApi = 'gyaan_api_key';
  static const _kLang = 'gyaan_lang';
  static const _kLen = 'gyaan_len';
  static const _kHist = 'gyaan_history';

  Future<String> getEffectiveApiKey() async {
    if (kBuildTimeApiKey.trim().isNotEmpty) return kBuildTimeApiKey.trim();
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getString(_kApi) ?? '').trim();
  }

  Future<String> getSavedApiKey() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getString(_kApi) ?? '').trim();
  }

  Future<void> saveApiKey(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kApi, key.trim());
  }

  Future<void> saveLanguage(String lang) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLang, lang);
  }

  Future<String> getLanguage() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kLang) ?? 'Hindi';
  }

  Future<void> saveLength(String len) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLen, len);
  }

  Future<String> getLength() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kLen) ?? 'Short';
  }

  Future<void> saveHistory(List<ChatMessage> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _kHist,
      list.map((e) => jsonEncode(e.toJson())).toList(),
    );
  }

  Future<List<ChatMessage>> loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_kHist);
    if (raw == null) return [];
    return raw
        .map((e) => ChatMessage.fromJson(Map<String, dynamic>.from(jsonDecode(e))))
        .toList();
  }

  Future<void> clearHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kHist);
  }
}

class GeminiService {
  static const _endpoint =
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent';

  Future<String> ask({
    required String prompt,
    required String apiKey,
    required String language,
    required String length,
    required List<ChatMessage> history,
  }) async {
    final cleanKey = apiKey.trim();
    if (cleanKey.isEmpty) {
      throw Exception('API Key नहीं मिली! Settings में जाकर अपनी Gemini API Key डालें।');
    }

    final lenNote = length == 'Short'
        ? 'जवाब छोटा (2-3 वाक्यों में) और सीधा दो।'
        : length == 'Medium'
            ? 'जवाब मध्यम (1-2 पैराग्राफ में) स्पष्ट दो।'
            : 'जवाब विस्तार से और बिंदुओं (points) में दो।';

    final systemInstruction =
        'तुम "ज्ञान AI" नाम के सहायक हो। हमेशा सरल $language में जवाब दो। $lenNote';

    final contents = >[];
    for (final m in history.where((x) => !x.isError).toList().reversed.take(6).toList().reversed) {
      contents.add({
        'role': m.isUser ? 'user' : 'model',
        'parts': [
          {'text': m.text}
        ],
      });
    }
    contents.add({
      'role': 'user',
      'parts': [
        {'text': prompt}
      ],
    });

    try {
      final res = await http
          .post(
            Uri.parse('$_endpoint?key=$cleanKey'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'system_instruction': {
                'parts': [
                  {'text': systemInstruction}
                ]
              },
              'contents': contents,
            }),
          )
          .timeout(const Duration(seconds: 30));

      if (res.statusCode == 200) {
        final jsonBody = jsonDecode(utf8.decode(res.bodyBytes));
        final text = jsonBody['candidates']?[0]?['content']?['parts']?[0]?['text'];
        if (text != null && text.toString().trim().isNotEmpty) {
          return text.toString().trim();
        }
        throw Exception('AI से कोई जवाब नहीं मिला।');
      } else if (res.statusCode == 400 || res.statusCode == 403) {
        throw Exception('API Key सही नहीं है या अनुमति नहीं है।');
      } else if (res.statusCode == 429) {
        throw Exception('बहुत अधिक अनुरोध हो गए हैं। थोड़ी देर बाद प्रयास करें।');
      } else {
        throw Exception('सर्वर त्रुटि (${res.statusCode})।');
      }
    } on SocketException {
      throw Exception('इंटरनेट कनेक्शन नहीं है।');
    } on TimeoutException {
      throw Exception('जवाब आने में अधिक समय लगा। दोबारा प्रयास करें।');
    } catch (e) {
      throw Exception(e.toString().replaceFirst('Exception: ', ''));
    }
  }
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final StorageService _storage = StorageService();
  final GeminiService _gemini = GeminiService();
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();

  List<ChatMessage> _messages = [];
  String _apiKey = '';
  String _language = 'Hindi';
  String _length = 'Short';
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final key = await _storage.getEffectiveApiKey();
    final lang = await _storage.getLanguage();
    final len = await _storage.getLength();
    final hist = await _storage.loadHistory();
    if (!mounted) return;
    setState(() {
      _apiKey = key;
      _language = lang;
      _length = len;
      _messages = hist;
    });
  }

  String _nowTime() {
    final now = DateTime.now();
    final h = now.hour.toString().padLeft(2, '0');
    final m = now.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  Future<void> _sendMessage() async {
    final text = _input.text.trim();
    if (text.isEmpty || _loading) return;

    final userMsg = ChatMessage(text: text, isUser: true, timeLabel: _nowTime());
    setState(() {
      _messages.add(userMsg);
      _loading = true;
    });
    _input.clear();
    await _storage.saveHistory(_messages);

    try {
      final reply = await _gemini.ask(
        prompt: text,
        apiKey: _apiKey,
        language: _language,
        length: _length,
        history: _messages.sublist(0, _messages.length - 1),
      );
      _messages.add(ChatMessage(text: reply, isUser: false, timeLabel: _nowTime()));
    } catch (e) {
      _messages.add(ChatMessage(
        text: e.toString().replaceFirst('Exception: ', ''),
        isUser: false,
        isError: true,
        timeLabel: _nowTime(),
      ));
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        await _storage.saveHistory(_messages);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) {
            _scroll.animateTo(
              _scroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
            );
          }
        });
      }
    }
  }

  Future<void> _openSettings() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const SettingsScreen()),
    );
    if (saved == true) {
      await _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('ज्ञान AI'),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_outline),
            onPressed: _messages.isEmpty
                ? null
                : () async {
                    await _storage.clearHistory();
                    setState(() => _messages.clear());
                  },
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: _openSettings,
          ),
        ],
      ),
      body: Column(
        children: [
          if (_apiKey.isEmpty)
            MaterialBanner(
              content: const Text('शुरू करने के लिए Settings में Gemini API Key डालें।'),
              actions: [
                TextButton(onPressed: _openSettings, child: const Text('सेटिंग्स')),
              ],
            ),
          Expanded(
            child: _messages.isEmpty
                ? const Center(child: Text('नमस्ते! अपना सवाल नीचे लिखें।'))
                : ListView.builder(
                    controller: _scroll,
                    itemCount: _messages.length,
                    itemBuilder: (_, i) {
                      final m = _messages[i];
                      return Align(
                        alignment: m.isUser ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          padding: const EdgeInsets.all(12),
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.of(context).size.width * 0.82,
                          ),
                          decoration: BoxDecoration(
                            color: m.isError
                                ? Theme.of(context).colorScheme.errorContainer
                                : m.isUser
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SelectableText(
                                m.text,
                                style: TextStyle(
                                  color: m.isError
                                      ? Theme.of(context).colorScheme.onErrorContainer
                                      : m.isUser
                                          ? Theme.of(context).colorScheme.onPrimary
                                          : Theme.of(context).colorScheme.onSurface,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(m.timeLabel, style: const TextStyle(fontSize: 10)),
                                  const SizedBox(width: 8),
                                  InkWell(
                                    onTap: () {
                                      Clipboard.setData(ClipboardData(text: m.text));
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(content: Text('कॉपी हो गया'), duration: Duration(seconds: 1)),
                                      );
                                    },
                                    child: const Icon(Icons.copy, size: 14),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (_loading) const LinearProgressIndicator(),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      decoration: const InputDecoration(
                        hintText: 'यहाँ सवाल लिखें...',
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _sendMessage(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _loading ? null : _sendMessage,
                    icon: const Icon(Icons.send),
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

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final StorageService _storage = StorageService();
  final TextEditingController _keyCtrl = TextEditingController();
  String _lang = 'Hindi';
  String _len = 'Short';

  @override
  void initState() {
    super.initState();
    _initSettings();
  }

  Future<void> _initSettings() async {
    _keyCtrl.text = await _storage.getSavedApiKey();
    _lang = await _storage.getLanguage();
    _len = await _storage.getLength();
    if (mounted) setState(() {});
  }

  Future<void> _saveSettings() async {
    await _storage.saveApiKey(_keyCtrl.text);
    await _storage.saveLanguage(_lang);
    await _storage.saveLength(_len);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('सेटिंग्स')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _keyCtrl,
            decoration: const InputDecoration(
              labelText: 'Gemini API Key (AIzaSy...)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            value: _lang,
            decoration: const InputDecoration(labelText: 'भाषा', border: OutlineInputBorder()),
            items: const ['Hindi', 'English', 'Marathi', 'Bengali', 'Tamil', 'Telugu', 'Gujarati']
                .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                .toList(),
            onChanged: (v) => setState(() => _lang = v ?? 'Hindi'),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            value: _len,
            decoration: const InputDecoration(labelText: 'जवाब की लंबाई', border: OutlineInputBorder()),
            items: const ['Short', 'Medium', 'Detailed']
                .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                .toList(),
            onChanged: (v) => setState(() => _len = v ?? 'Short'),
          ),
          const SizedBox(height: 24),
          FilledButton(onPressed: _saveSettings, child: const Text('सेव करें')),
        ],
      ),
    );
  }
}
