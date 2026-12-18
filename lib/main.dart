import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;

import 'crop_doctor_screen.dart';

void main() => runApp(const KrishiAI());

class KrishiAI extends StatelessWidget {
  const KrishiAI({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KrishiAI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.green),
        scaffoldBackgroundColor: const Color(0xFFF5F8F2),
      ),
      home: const AppController(),
    );
  }
}

class AppController extends StatefulWidget {
  const AppController({super.key});

  @override
  State<AppController> createState() => _AppControllerState();
}

class _AppControllerState extends State<AppController> {
  bool loading = true;
  bool loggedIn = false;
  String language = 'bn';
  int tab = 0;
  List<Map<String, dynamic>> farms = [];

  @override
  void initState() {
    super.initState();
    _loadSavedData();
  }

  Future<void> _loadSavedData() async {
    final prefs = await SharedPreferences.getInstance();
    final savedFarms = prefs.getString('krishiai_farms');
    language = prefs.getString('krishiai_language') ?? 'bn';
    loggedIn = prefs.getBool('krishiai_demo_login') ?? false;

    // Use the Flask backend as the source of farm records. Keep local cache as fallback.
    try {
      final response = await http.get(
        Uri.parse('http://10.0.2.2:5000/api/farms'),
      );
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        final remoteFarms = List<Map<String, dynamic>>.from(
          body['farms'] ?? [],
        );
        farms = remoteFarms.map((farm) {
          farm.putIfAbsent('problems', () => <String>[]);
          return farm;
        }).toList();
        await prefs.setString('krishiai_farms', jsonEncode(farms));
      } else if (savedFarms != null) {
        farms = List<Map<String, dynamic>>.from(jsonDecode(savedFarms));
      }
    } catch (_) {
      if (savedFarms != null) {
        farms = List<Map<String, dynamic>>.from(jsonDecode(savedFarms));
      }
    }

    if (mounted) setState(() => loading = false);
  }

  String tr(String key) =>
      translations[language]?[key] ??
      cropDoctorTranslations[language]?[key] ??
      cropDoctorGuidanceTranslations[language]?[key] ??
      translations['en']![key] ??
      cropDoctorTranslations['en']?[key] ??
      cropDoctorGuidanceTranslations['en']?[key] ??
      key;

  Future<void> _saveFarms() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('krishiai_farms', jsonEncode(farms));
  }

  Future<void> _changeLanguage(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('krishiai_language', value);
    setState(() => language = value);
  }

  Future<void> _loginDemo() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('krishiai_demo_login', true);
    setState(() => loggedIn = true);
  }

  Future<void> _logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('krishiai_demo_login', false);
    setState(() => loggedIn = false);
  }

  Future<void> _addFarm() async {
    final nameCtrl = TextEditingController();
    final areaCtrl = TextEditingController();
    final locationCtrl = TextEditingController();
    final cropCtrl = TextEditingController();
    String unit = 'Acre';

    final newFarm = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(tr('addFarm')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(labelText: tr('farmName')),
                ),
                TextField(
                  controller: areaCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: tr('area')),
                ),
                DropdownButton<String>(
                  value: unit,
                  isExpanded: true,
                  items: const ['Acre', 'Bigha', 'Hectare']
                      .map((u) => DropdownMenuItem(value: u, child: Text(u)))
                      .toList(),
                  onChanged: (value) {
                    if (value != null) setDialogState(() => unit = value);
                  },
                ),
                TextField(
                  controller: locationCtrl,
                  decoration: InputDecoration(labelText: tr('location')),
                ),
                TextField(
                  controller: cropCtrl,
                  decoration: InputDecoration(labelText: tr('crop')),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(tr('cancel')),
            ),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    SnackBar(content: Text(tr('farmNameRequired'))),
                  );
                  return;
                }
                Navigator.pop(dialogContext, {
                  'name': nameCtrl.text.trim(),
                  'area': areaCtrl.text.trim(),
                  'unit': unit,
                  'location': locationCtrl.text.trim(),
                  'crop': cropCtrl.text.trim(),
                  'problems': <String>[],
                });
              },
              child: Text(tr('save')),
            ),
          ],
        ),
      ),
    );

    if (newFarm != null) {
      try {
        final response = await http.post(
          Uri.parse('http://10.0.2.2:5000/api/farms'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'name': newFarm['name'],
            'area': double.tryParse(newFarm['area'].toString()) ?? 0,
            'unit': newFarm['unit'],
            'location': newFarm['location'],
            'crop': newFarm['crop'],
          }),
        );

        if (response.statusCode == 201) {
          final body = jsonDecode(response.body) as Map<String, dynamic>;
          final savedFarm = Map<String, dynamic>.from(body['farm']);
          savedFarm['problems'] = <String>[];
          setState(() => farms.add(savedFarm));
          await _saveFarms();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(body['message'] ?? 'Farm added successfully'),
              ),
            );
          }
        } else {
          final body = jsonDecode(response.body);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  body['message'] ?? 'Could not save farm to backend',
                ),
              ),
            );
          }
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Cannot connect to KrishiAI backend. Check that Flask is running.',
              ),
            ),
          );
        }
      }
    }
  }

  Future<void> _updateFarm(int index, Map<String, dynamic> updatedFarm) async {
    final farmId = updatedFarm['id'];
    if (farmId == null) return;

    try {
      final response = await http.put(
        Uri.parse('http://10.0.2.2:5000/api/farms/$farmId'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'name': updatedFarm['name'],
          'area': double.tryParse(updatedFarm['area'].toString()) ?? 0,
          'unit': updatedFarm['unit'],
          'location': updatedFarm['location'],
          'crop': updatedFarm['crop'],
        }),
      );

      final body = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && body['success'] == true) {
        final savedFarm = Map<String, dynamic>.from(body['farm']);
        savedFarm['problems'] = updatedFarm['problems'] ?? <String>[];
        if (!mounted) return;
        setState(() => farms[index] = savedFarm);
        await _saveFarms();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(body['message'] ?? 'Farm updated successfully'),
            ),
          );
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(body['message'] ?? 'Could not update farm')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Cannot connect to KrishiAI backend. Check that Flask is running.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _deleteFarm(int farmId) async {
    try {
      final response = await http.delete(
        Uri.parse('http://10.0.2.2:5000/api/farms/$farmId'),
      );
      final body = jsonDecode(response.body) as Map<String, dynamic>;

      if (response.statusCode == 200 && body['success'] == true) {
        if (!mounted) return;
        setState(() => farms.removeWhere((farm) => farm['id'] == farmId));
        await _saveFarms();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(body['message'] ?? 'Farm deleted successfully'),
            ),
          );
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(body['message'] ?? 'Could not delete farm')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Cannot connect to KrishiAI backend. Check that Flask is running.',
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (!loggedIn) {
      return LoginScreen(
        t: tr,
        language: language,
        onLogin: _loginDemo,
        onLanguageChanged: _changeLanguage,
      );
    }

    final screens = [
      HomeScreen(
        t: tr,
        farmCount: farms.length,
        onAddFarm: _addFarm,
        onOpenCropDoctor: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => CropDoctorScreen(t: tr, language: language),
          ),
        ),
      ),
      FarmsScreen(
        t: tr,
        farms: farms,
        onAddFarm: _addFarm,
        onFarmUpdated: _updateFarm,
        onFarmDeleted: _deleteFarm,
      ),
      SoilWaterScreen(t: tr),
      SettingsScreen(
        t: tr,
        language: language,
        onLanguageChanged: _changeLanguage,
        onLogout: _logout,
      ),
    ];

    return Scaffold(
      body: screens[tab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (index) => setState(() => tab = index),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.home_outlined),
            label: tr('home'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.agriculture),
            label: tr('farms'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.water_drop_outlined),
            label: tr('soilWater'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.settings_outlined),
            label: tr('settings'),
          ),
        ],
      ),
    );
  }
}

class LoginScreen extends StatefulWidget {
  final String Function(String) t;
  final String language;
  final VoidCallback onLogin;
  final Function(String) onLanguageChanged;
  const LoginScreen({
    super.key,
    required this.t,
    required this.language,
    required this.onLogin,
    required this.onLanguageChanged,
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final emailCtrl = TextEditingController();
  final passwordCtrl = TextEditingController();
  final formKey = GlobalKey<FormState>();
  bool signupMode = false;
  bool passwordVisible = false;

  @override
  void dispose() {
    emailCtrl.dispose();
    passwordCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Column(
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(28, 34, 28, 38),
                    decoration: const BoxDecoration(
                      color: Color(0xFF1D5B37),
                      borderRadius: BorderRadius.vertical(
                        bottom: Radius.circular(36),
                      ),
                    ),
                    child: Column(
                      children: [
                        Container(
                          width: 82,
                          height: 82,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.14),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.35),
                            ),
                          ),
                          child: const Icon(
                            Icons.eco_rounded,
                            size: 48,
                            color: Color(0xFFDDF4B5),
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'KrishiAI',
                          style: TextStyle(
                            fontSize: 32,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                            letterSpacing: 0.3,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          t('tagline'),
                          style: const TextStyle(
                            color: Color(0xFFE0ECDD),
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 18),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.wb_sunny_outlined,
                              color: Color(0xFFFFD780),
                              size: 18,
                            ),
                            const SizedBox(width: 7),
                            Text(
                              t('welcome'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 26, 22, 20),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            signupMode ? t('signup') : t('login'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF203629),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            t('tagline'),
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.grey.shade700),
                          ),
                          const SizedBox(height: 22),
                          Card(
                            elevation: 2,
                            shadowColor: const Color(0x221D5B37),
                            color: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(24),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(22),
                              child: Form(
                                key: formKey,
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    TextFormField(
                                      controller: emailCtrl,
                                      keyboardType: TextInputType.emailAddress,
                                      textInputAction: TextInputAction.next,
                                      autofillHints: const [
                                        AutofillHints.email,
                                      ],
                                      validator: (value) {
                                        final email = value?.trim() ?? '';
                                        if (email.isEmpty ||
                                            !email.contains('@') ||
                                            !email.contains('.'))
                                          return t('fillFields');
                                        return null;
                                      },
                                      decoration: InputDecoration(
                                        labelText: t('email'),
                                        prefixIcon: const Icon(
                                          Icons.mail_outline_rounded,
                                        ),
                                        filled: true,
                                        fillColor: const Color(0xFFF5F8F3),
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                          borderSide: BorderSide.none,
                                        ),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                          borderSide: const BorderSide(
                                            color: Color(0xFFE4EBE2),
                                          ),
                                        ),
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                          borderSide: const BorderSide(
                                            color: Color(0xFF38834F),
                                            width: 1.5,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 15),
                                    TextFormField(
                                      controller: passwordCtrl,
                                      obscureText: !passwordVisible,
                                      textInputAction: TextInputAction.done,
                                      autofillHints: const [
                                        AutofillHints.password,
                                      ],
                                      validator: (value) =>
                                          value == null || value.isEmpty
                                          ? t('fillFields')
                                          : null,
                                      onFieldSubmitted: (_) {
                                        if (formKey.currentState?.validate() ??
                                            false)
                                          widget.onLogin();
                                      },
                                      decoration: InputDecoration(
                                        labelText: t('password'),
                                        prefixIcon: const Icon(
                                          Icons.lock_outline_rounded,
                                        ),
                                        suffixIcon: IconButton(
                                          tooltip: passwordVisible
                                              ? 'Hide password'
                                              : 'Show password',
                                          onPressed: () => setState(
                                            () => passwordVisible =
                                                !passwordVisible,
                                          ),
                                          icon: Icon(
                                            passwordVisible
                                                ? Icons.visibility_off_outlined
                                                : Icons.visibility_outlined,
                                          ),
                                        ),
                                        filled: true,
                                        fillColor: const Color(0xFFF5F8F3),
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                          borderSide: BorderSide.none,
                                        ),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                          borderSide: const BorderSide(
                                            color: Color(0xFFE4EBE2),
                                          ),
                                        ),
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                          borderSide: const BorderSide(
                                            color: Color(0xFF38834F),
                                            width: 1.5,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 22),
                                    SizedBox(
                                      height: 54,
                                      child: FilledButton.icon(
                                        onPressed: () {
                                          if (formKey.currentState
                                                  ?.validate() ??
                                              false)
                                            widget.onLogin();
                                        },
                                        icon: const Icon(
                                          Icons.arrow_forward_rounded,
                                        ),
                                        label: Text(
                                          t('continue'),
                                          style: const TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        style: FilledButton.styleFrom(
                                          backgroundColor: const Color(
                                            0xFF267347,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              16,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Center(
                                      child: TextButton(
                                        onPressed: () => setState(
                                          () => signupMode = !signupMode,
                                        ),
                                        child: Text(
                                          signupMode
                                              ? t('switchLogin')
                                              : t('createAccount'),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: const Color(0xFFE4EBE2),
                                ),
                              ),
                              child: DropdownButton<String>(
                                value: widget.language,
                                underline: const SizedBox.shrink(),
                                borderRadius: BorderRadius.circular(14),
                                items: const [
                                  DropdownMenuItem(
                                    value: 'bn',
                                    child: Text('বাংলা'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'hi',
                                    child: Text('हिन्दी'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'en',
                                    child: Text('English'),
                                  ),
                                ],
                                onChanged: (value) {
                                  if (value != null)
                                    widget.onLanguageChanged(value);
                                },
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            t('demoLoginNote'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey.shade700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class HomeScreen extends StatelessWidget {
  final String Function(String) t;
  final int farmCount;
  final VoidCallback onAddFarm;
  final VoidCallback onOpenCropDoctor;
  const HomeScreen({
    super.key,
    required this.t,
    required this.farmCount,
    required this.onAddFarm,
    required this.onOpenCropDoctor,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Row(
            children: [
              const CircleAvatar(
                backgroundColor: Color(0xFFDBEFDC),
                child: Icon(Icons.eco, color: Colors.green),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'KrishiAI',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                  ),
                  Text(t('tagline')),
                ],
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text(
            t('welcome'),
            style: const TextStyle(fontSize: 25, fontWeight: FontWeight.bold),
          ),
          Text(t('farmOverview')),
          const SizedBox(height: 14),
          Card(
            color: const Color(0xFFE0F2E1),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  const Icon(Icons.agriculture, size: 42, color: Colors.green),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t('myFarms'),
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 18,
                          ),
                        ),
                        Text('$farmCount ${t('registeredFarms')}'),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: onAddFarm,
                    icon: const Icon(Icons.add_circle, color: Colors.green),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            t('services'),
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          _serviceCard(
            context,
            Icons.document_scanner,
            t('cropDoctor'),
            t('cropDoctorDesc'),
            onTap: onOpenCropDoctor,
          ),
          _serviceCard(
            context,
            Icons.water_drop,
            t('soilWater'),
            t('soilWaterDesc'),
          ),
          _serviceCard(
            context,
            Icons.cloud_outlined,
            t('weather'),
            t('weatherDesc'),
          ),
          _serviceCard(
            context,
            Icons.smart_toy_outlined,
            t('assistant'),
            t('assistantDesc'),
          ),
          const SizedBox(height: 16),
          Card(
            child: ListTile(
              leading: const Icon(Icons.lightbulb, color: Colors.orange),
              title: Text(t('tipTitle')),
              subtitle: Text(t('tip')),
            ),
          ),
        ],
      ),
    );
  }
}

Widget _serviceCard(
  BuildContext context,
  IconData icon,
  String title,
  String description, {
  VoidCallback? onTap,
}) {
  return Card(
    child: ListTile(
      leading: CircleAvatar(
        backgroundColor: const Color(0xFFE2F2E2),
        child: Icon(icon, color: Colors.green),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
      subtitle: Text(description),
      trailing: const Icon(Icons.chevron_right),
      onTap:
          onTap ??
          () => ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$title - coming soon'))),
    ),
  );
}

class FarmsScreen extends StatelessWidget {
  final String Function(String) t;
  final List<Map<String, dynamic>> farms;
  final VoidCallback onAddFarm;
  final Future<void> Function(int, Map<String, dynamic>) onFarmUpdated;
  final Future<void> Function(int) onFarmDeleted;
  const FarmsScreen({
    super.key,
    required this.t,
    required this.farms,
    required this.onAddFarm,
    required this.onFarmUpdated,
    required this.onFarmDeleted,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(t('myFarms'))),
      body: farms.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.agriculture, size: 70, color: Colors.green),
                  const SizedBox(height: 10),
                  Text(t('noFarms')),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: onAddFarm,
                    icon: const Icon(Icons.add),
                    label: Text(t('addFarm')),
                  ),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: farms.length,
              itemBuilder: (context, index) {
                final farm = farms[index];
                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: ListTile(
                    contentPadding: const EdgeInsets.all(14),
                    leading: const CircleAvatar(
                      backgroundColor: Color(0xFFE1F1E1),
                      child: Icon(Icons.grass, color: Colors.green),
                    ),
                    title: Text(
                      farm['name'] ?? '',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      '${farm['crop'] ?? ''}\n${farm['area'] ?? ''} ${farm['unit'] ?? ''}\n${farm['location'] ?? ''}',
                      maxLines: 3,
                    ),
                    isThreeLine: true,
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => showFarmDetails(
                      context,
                      farm,
                      t,
                      (updated) => onFarmUpdated(index, updated),
                      onFarmDeleted,
                    ),
                  ),
                );
              },
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: onAddFarm,
        icon: const Icon(Icons.add),
        label: Text(t('addFarm')),
      ),
    );
  }
}

void showFarmDetails(
  BuildContext context,
  Map<String, dynamic> farm,
  String Function(String) t,
  Future<void> Function(Map<String, dynamic>) onUpdated,
  Future<void> Function(int) onDeleted,
) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (context) => FarmDetailsSheet(
      farm: farm,
      t: t,
      onUpdated: onUpdated,
      onDeleted: onDeleted,
    ),
  );
}

class FarmDetailsSheet extends StatefulWidget {
  final Map<String, dynamic> farm;
  final String Function(String) t;
  final Future<void> Function(Map<String, dynamic>) onUpdated;
  final Future<void> Function(int) onDeleted;
  const FarmDetailsSheet({
    super.key,
    required this.farm,
    required this.t,
    required this.onUpdated,
    required this.onDeleted,
  });

  @override
  State<FarmDetailsSheet> createState() => _FarmDetailsSheetState();
}

class _FarmDetailsSheetState extends State<FarmDetailsSheet> {
  late List<String> problems;

  @override
  void initState() {
    super.initState();
    problems = List<String>.from(widget.farm['problems'] ?? []);
  }

  Future<void> _editFarm() async {
    final nameCtrl = TextEditingController(
      text: widget.farm['name']?.toString() ?? '',
    );
    final areaCtrl = TextEditingController(
      text: widget.farm['area']?.toString() ?? '',
    );
    final locationCtrl = TextEditingController(
      text: widget.farm['location']?.toString() ?? '',
    );
    final cropCtrl = TextEditingController(
      text: widget.farm['crop']?.toString() ?? '',
    );
    String unit = widget.farm['unit']?.toString() ?? 'Acre';

    final edited = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(widget.t('editFarm')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(labelText: widget.t('farmName')),
                ),
                TextField(
                  controller: areaCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(labelText: widget.t('area')),
                ),
                DropdownButton<String>(
                  value: ['Acre', 'Bigha', 'Hectare'].contains(unit)
                      ? unit
                      : 'Acre',
                  isExpanded: true,
                  items: const ['Acre', 'Bigha', 'Hectare']
                      .map((u) => DropdownMenuItem(value: u, child: Text(u)))
                      .toList(),
                  onChanged: (value) {
                    if (value != null) setDialogState(() => unit = value);
                  },
                ),
                TextField(
                  controller: locationCtrl,
                  decoration: InputDecoration(labelText: widget.t('location')),
                ),
                TextField(
                  controller: cropCtrl,
                  decoration: InputDecoration(labelText: widget.t('crop')),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(widget.t('cancel')),
            ),
            FilledButton(
              onPressed: () {
                final area = double.tryParse(areaCtrl.text.trim());
                if (nameCtrl.text.trim().isEmpty || area == null || area <= 0) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    SnackBar(content: Text(widget.t('validFarmDetails'))),
                  );
                  return;
                }
                final updated = Map<String, dynamic>.from(widget.farm);
                updated.addAll({
                  'name': nameCtrl.text.trim(),
                  'area': area,
                  'unit': unit,
                  'location': locationCtrl.text.trim(),
                  'crop': cropCtrl.text.trim(),
                });
                Navigator.pop(dialogContext, updated);
              },
              child: Text(widget.t('save')),
            ),
          ],
        ),
      ),
    );

    if (edited != null) {
      await widget.onUpdated(edited);
      if (mounted) Navigator.pop(context);
    }
  }

  Future<void> _confirmDeleteFarm() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(widget.t('deleteFarm')),
        content: Text(widget.t('deleteFarmConfirmation')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(widget.t('cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(widget.t('delete')),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final farmId = widget.farm['id'];
      if (farmId != null) {
        await widget.onDeleted(farmId as int);
        if (mounted) Navigator.pop(context);
      }
    }
  }

  Future<void> _addProblem() async {
    final problemCtrl = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(widget.t('addProblem')),
        content: TextField(
          controller: problemCtrl,
          maxLines: 3,
          decoration: InputDecoration(hintText: widget.t('problemHint')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(widget.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, problemCtrl.text),
            child: Text(widget.t('save')),
          ),
        ],
      ),
    );
    if (value != null && value.trim().isNotEmpty) {
      setState(() => problems.add(value.trim()));
      final updatedFarm = Map<String, dynamic>.from(widget.farm);
      updatedFarm['problems'] = List<String>.from(problems);
      widget.onUpdated(updatedFarm);
    }
  }

  @override
  Widget build(BuildContext context) {
    final farm = widget.farm;
    final t = widget.t;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                farm['name'] ?? '',
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                ),
              ),
              ListTile(
                leading: const Icon(Icons.grass),
                title: Text('${t('crop')}: ${farm['crop'] ?? '-'}'),
              ),
              ListTile(
                leading: const Icon(Icons.square_foot),
                title: Text(
                  '${t('area')}: ${farm['area'] ?? '-'} ${farm['unit'] ?? ''}',
                ),
              ),
              ListTile(
                leading: const Icon(Icons.location_on),
                title: Text('${t('location')}: ${farm['location'] ?? '-'}'),
              ),
              const Divider(),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _editFarm,
                      icon: const Icon(Icons.edit_outlined),
                      label: Text(t('editFarm')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.red,
                      ),
                      onPressed: _confirmDeleteFarm,
                      icon: const Icon(Icons.delete_outline),
                      label: Text(t('delete')),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                t('problemHistory'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              if (problems.isEmpty) Text(t('noProblems')),
              ...problems.map(
                (p) => ListTile(
                  leading: const Icon(
                    Icons.warning_amber,
                    color: Colors.orange,
                  ),
                  title: Text(p),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _addProblem,
                  icon: const Icon(Icons.add),
                  label: Text(t('addProblem')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SoilWaterScreen extends StatefulWidget {
  final String Function(String) t;
  const SoilWaterScreen({super.key, required this.t});

  @override
  State<SoilWaterScreen> createState() => _SoilWaterScreenState();
}

class _SoilWaterScreenState extends State<SoilWaterScreen> {
  String testType = 'soil';
  String result = '';
  final phCtrl = TextEditingController();
  final nCtrl = TextEditingController();
  final pCtrl = TextEditingController();
  final kCtrl = TextEditingController();
  final moistureCtrl = TextEditingController();
  final tdsCtrl = TextEditingController();
  final ecCtrl = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    return Scaffold(
      appBar: AppBar(title: Text(t('soilWater'))),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  Text(
                    t('chooseTest'),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<String>(
                    segments: [
                      ButtonSegment(value: 'soil', label: Text(t('soilTest'))),
                      ButtonSegment(
                        value: 'water',
                        label: Text(t('waterTest')),
                      ),
                    ],
                    selected: {testType},
                    onSelectionChanged: (values) => setState(() {
                      testType = values.first;
                      result = '';
                    }),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (testType == 'soil') ...[
            _numberField(phCtrl, t('ph'), '0–14'),
            _numberField(nCtrl, t('nitrogen')),
            _numberField(pCtrl, t('phosphorus')),
            _numberField(kCtrl, t('potassium')),
            _numberField(moistureCtrl, t('moisture')),
          ] else ...[
            _numberField(phCtrl, t('ph'), '0–14'),
            _numberField(tdsCtrl, t('tds')),
            _numberField(ecCtrl, t('ec')),
          ],
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => setState(() => result = t('demoAnalysis')),
              icon: const Icon(Icons.analytics),
              label: Text(t('analyze')),
            ),
          ),
          if (result.isNotEmpty)
            Card(
              color: const Color(0xFFE5F2E4),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(result),
              ),
            ),
          const SizedBox(height: 10),
          Text(
            t('testDisclaimer'),
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ],
      ),
    );
  }

  Widget _numberField(
    TextEditingController controller,
    String label, [
    String? hint,
  ]) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }
}

class SettingsScreen extends StatelessWidget {
  final String Function(String) t;
  final String language;
  final Function(String) onLanguageChanged;
  final VoidCallback onLogout;
  const SettingsScreen({
    super.key,
    required this.t,
    required this.language,
    required this.onLanguageChanged,
    required this.onLogout,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Text(
            t('settings'),
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 18),
          Card(
            child: ListTile(
              leading: const Icon(Icons.language, color: Colors.green),
              title: Text(t('language')),
              subtitle: DropdownButton<String>(
                value: language,
                isExpanded: true,
                items: const [
                  DropdownMenuItem(value: 'bn', child: Text('বাংলা')),
                  DropdownMenuItem(value: 'hi', child: Text('हिन्दी')),
                  DropdownMenuItem(value: 'en', child: Text('English')),
                ],
                onChanged: (value) {
                  if (value != null) onLanguageChanged(value);
                },
              ),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.security, color: Colors.green),
              title: Text(t('security')),
              subtitle: Text(t('localStorageNotice')),
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: onLogout,
              icon: const Icon(Icons.logout),
              label: Text(t('logout')),
            ),
          ),
        ],
      ),
    );
  }
}

const Map<String, Map<String, String>> translations = {
  'en': {
    'home': 'Home',
    'farms': 'My Farms',
    'soilWater': 'Soil & Water Doctor',
    'settings': 'Settings',
    'tagline': 'Smart Farming Assistant',
    'welcome': 'Hello, Farmer! 👋',
    'farmOverview': 'Your farm overview',
    'myFarms': 'My Farms',
    'registeredFarms': 'farms',
    'services': 'Farming Services',
    'cropDoctor': 'Crop Doctor',
    'cropDoctorDesc': 'Identify crop problems',
    'soilWaterDesc': 'Enter soil and water test readings',
    'weather': 'Weather',
    'weatherDesc': 'Weather information',
    'assistant': 'AI Farming Assistant',
    'assistantDesc': 'Ask farming questions',
    'tipTitle': 'Farming Tip',
    'tip': 'Check soil moisture before watering your crops.',
    'login': 'Login',
    'signup': 'Create Account',
    'email': 'Email',
    'password': 'Password',
    'continue': 'Continue',
    'createAccount': 'Create account',
    'switchLogin': 'Already have an account? Login',
    'fillFields': 'Please enter email and password',
    'demoLoginNote':
        'Demo login only. Real authentication will be added later.',
    'addFarm': 'Add Farm',
    'editFarm': 'Edit Farm',
    'deleteFarm': 'Delete Farm',
    'delete': 'Delete',
    'deleteFarmConfirmation':
        'Are you sure you want to permanently delete this farm?',
    'validFarmDetails': 'Enter a farm name and a valid area greater than zero.',
    'farmName': 'Farm name',
    'farmNameRequired': 'Please enter a farm name',
    'area': 'Farm area',
    'location': 'Location',
    'crop': 'Current crop',
    'save': 'Save',
    'cancel': 'Cancel',
    'noFarms': 'You have not added any farms yet.',
    'problemHistory': 'Problem history',
    'noProblems': 'No problems recorded yet.',
    'addProblem': 'Add problem',
    'problemHint': 'Describe the problem',
    'chooseTest': 'Choose a test',
    'soilTest': 'Soil Test',
    'waterTest': 'Water Test',
    'ph': 'pH',
    'nitrogen': 'Nitrogen (N)',
    'phosphorus': 'Phosphorus (P)',
    'potassium': 'Potassium (K)',
    'moisture': 'Soil moisture (%)',
    'tds': 'TDS (ppm)',
    'ec': 'EC',
    'analyze': 'Interpret readings',
    'demoAnalysis': 'Demo only: readings entered. Accurate recommendations require valid test results, the crop, and local conditions.',
    'testDisclaimer': 'Use readings from a test kit or laboratory. A phone alone cannot measure soil or water quality.',
    'language': 'App language',
    'security': 'Data storage',
    'localStorageNotice': 'Demo data is stored locally on this device; this is not secure cloud authentication.',
    'logout': 'Logout',
  },
  'bn': {
    'home': 'হোম',
    'farms': 'আমার খামার',
    'soilWater': 'মাটি ও জল ডাক্তার',
    'settings': 'সেটিংস',
    'tagline': 'স্মার্ট কৃষি সহায়ক',
    'welcome': 'স্বাগতম কৃষক! 👋',
    'farmOverview': 'আপনার খামারের তথ্য',
    'myFarms': 'আমার খামার',
    'registeredFarms': 'টি খামার',
    'services': 'কৃষি পরিষেবা',
    'cropDoctor': 'ফসল ডাক্তার',
    'cropDoctorDesc': 'ফসলের সমস্যা শনাক্ত করুন',
    'soilWaterDesc': 'মাটি ও জলের পরীক্ষার মান লিখুন',
    'weather': 'আবহাওয়া',
    'weatherDesc': 'আবহাওয়ার তথ্য',
    'assistant': 'AI কৃষি সহায়ক',
    'assistantDesc': 'কৃষি সম্পর্কে প্রশ্ন করুন',
    'tipTitle': 'কৃষি পরামর্শ',
    'tip': 'জল দেওয়ার আগে মাটির আর্দ্রতা পরীক্ষা করুন।',
    'login': 'লগইন',
    'signup': 'নতুন অ্যাকাউন্ট',
    'email': 'ইমেল',
    'password': 'পাসওয়ার্ড',
    'continue': 'চালিয়ে যান',
    'createAccount': 'অ্যাকাউন্ট তৈরি করুন',
    'switchLogin': 'অ্যাকাউন্ট আছে? লগইন করুন',
    'fillFields': 'ইমেল ও পাসওয়ার্ড লিখুন',
    'demoLoginNote': 'এটি ডেমো লগইন। আসল লগইন পরে যুক্ত হবে।',
    'addFarm': 'খামার যোগ করুন',
    'editFarm': 'খামার সম্পাদনা করুন',
    'deleteFarm': 'খামার মুছুন',
    'delete': 'মুছুন',
    'deleteFarmConfirmation':
        'আপনি কি নিশ্চিত যে এই খামারটি স্থায়ীভাবে মুছতে চান?',
    'validFarmDetails': 'খামারের নাম এবং শূন্যের বেশি সঠিক জমির পরিমাণ লিখুন।',
    'farmName': 'খামারের নাম',
    'farmNameRequired': 'খামারের নাম লিখুন',
    'area': 'জমির পরিমাণ',
    'location': 'অবস্থান',
    'crop': 'বর্তমান ফসল',
    'save': 'সংরক্ষণ',
    'cancel': 'বাতিল',
    'noFarms': 'এখনও কোনো খামার যোগ করা হয়নি।',
    'problemHistory': 'সমস্যার ইতিহাস',
    'noProblems': 'এখনও কোনো সমস্যা লেখা হয়নি।',
    'addProblem': 'সমস্যা যোগ করুন',
    'problemHint': 'সমস্যাটি লিখুন',
    'chooseTest': 'পরীক্ষা নির্বাচন করুন',
    'soilTest': 'মাটি পরীক্ষা',
    'waterTest': 'জল পরীক্ষা',
    'ph': 'pH',
    'nitrogen': 'নাইট্রোজেন (N)',
    'phosphorus': 'ফসফরাস (P)',
    'potassium': 'পটাশিয়াম (K)',
    'moisture': 'মাটির আর্দ্রতা (%)',
    'tds': 'TDS (ppm)',
    'ec': 'EC',
    'analyze': 'পরিমাপ ব্যাখ্যা করুন',
    'demoAnalysis': 'ডেমো: পরীক্ষার মান নেওয়া হয়েছে। সঠিক পরামর্শের জন্য প্রকৃত পরীক্ষার ফল, ফসল ও স্থানীয় পরিস্থিতি দরকার।',
    'testDisclaimer': 'টেস্ট কিট বা ল্যাবের মান ব্যবহার করুন। শুধু ফোন দিয়ে মাটি বা জলের গুণমান মাপা যায় না।',
    'language': 'অ্যাপের ভাষা',
    'security': 'তথ্য সংরক্ষণ',
    'localStorageNotice':
        'ডেমো তথ্য এই ডিভাইসে সংরক্ষিত; এটি নিরাপদ ক্লাউড লগইন নয়।',
    'logout': 'লগআউট',
  },
  'hi': {
    'home': 'होम',
    'farms': 'मेरे खेत',
    'soilWater': 'मिट्टी और पानी डॉक्टर',
    'settings': 'सेटिंग्स',
    'tagline': 'स्मार्ट खेती सहायक',
    'welcome': 'नमस्ते किसान! 👋',
    'farmOverview': 'आपके खेत की जानकारी',
    'myFarms': 'मेरे खेत',
    'registeredFarms': 'खेत',
    'services': 'कृषि सेवाएँ',
    'cropDoctor': 'फसल डॉक्टर',
    'cropDoctorDesc': 'फसल की समस्याएँ पहचानें',
    'soilWaterDesc': 'मिट्टी और पानी की टेस्ट रीडिंग डालें',
    'weather': 'मौसम',
    'weatherDesc': 'मौसम की जानकारी',
    'assistant': 'AI कृषि सहायक',
    'assistantDesc': 'खेती से जुड़े सवाल पूछें',
    'tipTitle': 'कृषि सुझाव',
    'tip': 'सिंचाई से पहले मिट्टी की नमी जाँचें।',
    'login': 'लॉगिन',
    'signup': 'खाता बनाएँ',
    'email': 'ईमेल',
    'password': 'पासवर्ड',
    'continue': 'जारी रखें',
    'createAccount': 'खाता बनाएँ',
    'switchLogin': 'पहले से खाता है? लॉगिन करें',
    'fillFields': 'ईमेल और पासवर्ड भरें',
    'demoLoginNote': 'डेमो लॉगिन। वास्तविक लॉगिन बाद में जोड़ा जाएगा।',
    'addFarm': 'खेत जोड़ें',
    'editFarm': 'खेत संपादित करें',
    'deleteFarm': 'खेत हटाएँ',
    'delete': 'हटाएँ',
    'deleteFarmConfirmation':
        'क्या आप इस खेत को स्थायी रूप से हटाना चाहते हैं?',
    'validFarmDetails': 'खेत का नाम और शून्य से अधिक सही क्षेत्रफल दर्ज करें।',
    'farmName': 'खेत का नाम',
    'farmNameRequired': 'खेत का नाम लिखें',
    'area': 'खेत का क्षेत्रफल',
    'location': 'स्थान',
    'crop': 'वर्तमान फसल',
    'save': 'सेव करें',
    'cancel': 'रद्द करें',
    'noFarms': 'अभी कोई खेत नहीं जोड़ा गया।',
    'problemHistory': 'समस्या इतिहास',
    'noProblems': 'अभी कोई समस्या दर्ज नहीं है।',
    'addProblem': 'समस्या जोड़ें',
    'problemHint': 'समस्या लिखें',
    'chooseTest': 'टेस्ट चुनें',
    'soilTest': 'मिट्टी टेस्ट',
    'waterTest': 'पानी टेस्ट',
    'ph': 'pH',
    'nitrogen': 'नाइट्रोजन (N)',
    'phosphorus': 'फॉस्फोरस (P)',
    'potassium': 'पोटैशियम (K)',
    'moisture': 'मिट्टी की नमी (%)',
    'tds': 'TDS (ppm)',
    'ec': 'EC',
    'analyze': 'रीडिंग समझें',
    'demoAnalysis': 'डेमो: रीडिंग दर्ज हुई। सही सलाह के लिए वास्तविक टेस्ट, फसल और स्थानीय जानकारी आवश्यक है।',
    'testDisclaimer': 'टेस्ट किट या लैब की रीडिंग इस्तेमाल करें। केवल फोन मिट्टी या पानी की गुणवत्ता नहीं माप सकता।',
    'language': 'ऐप की भाषा',
    'security': 'डेटा स्टोरेज',
    'localStorageNotice':
        'डेमो डेटा इस डिवाइस पर सेव है; यह सुरक्षित क्लाउड लॉगिन नहीं है।',
    'logout': 'लॉगआउट',
  },
};
