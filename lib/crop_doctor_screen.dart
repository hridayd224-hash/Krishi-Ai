import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

class CropDoctorScreen extends StatefulWidget {
  final String Function(String) t;

  const CropDoctorScreen({super.key, required this.t});

  @override
  State<CropDoctorScreen> createState() => _CropDoctorScreenState();
}

class _CropDoctorScreenState extends State<CropDoctorScreen> {
  static const _crops = ['rice', 'wheat', 'potato', 'tomato', 'maize', 'cotton', 'other'];
  static const _symptoms = [
    'spots',
    'yellowing',
    'wilting',
    'curling',
    'holes',
    'insects',
    'sticky',
    'stunted',
    'whiteGrowth',
  ];

  String _crop = 'potato';
  String _soilState = 'normal';
  final Set<String> _selectedSymptoms = {};
  _CropAdvice? _advice;
  final ImagePicker _imagePicker = ImagePicker();
  XFile? _photo;
  Map<String, dynamic>? _photoDiagnosis;
  bool _analyzingPhoto = false;
  String? _photoError;

  @override
  void initState() {
    super.initState();
    unawaited(_recoverLostPhoto());
  }

  Future<void> _recoverLostPhoto() async {
    try {
      final response = await _imagePicker.retrieveLostData();
      final files = response.files;
      if (files != null && files.isNotEmpty && mounted) {
        setState(() => _photo = files.first);
      }
    } catch (_) {
      // A missing or unrecoverable temporary photo should not block the screen.
    }
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final photo = await _imagePicker.pickImage(
        source: source,
        maxWidth: 1800,
        imageQuality: 86,
      );
      if (photo == null || !mounted) return;
      setState(() {
        _photo = photo;
        _photoDiagnosis = null;
        _photoError = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _photoError = widget.t('photoCaptureError'));
    }
  }

  Future<void> _analyzePhoto() async {
    final photo = _photo;
    if (photo == null) return;

    setState(() {
      _analyzingPhoto = true;
      _photoError = null;
      _photoDiagnosis = null;
    });

    try {
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('http://10.0.2.2:5000/api/crop/diagnose'),
      )
        ..fields['crop'] = _crop
        ..fields['soil_state'] = _soilState
        ..fields['symptoms'] = _selectedSymptoms.join(',')
        ..files.add(await http.MultipartFile.fromPath('image', photo.path));

      // The first analysis may download the model to the Flask computer.
      final streamed = await request.send().timeout(const Duration(minutes: 5));
      final response = await http.Response.fromStream(streamed);
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception(data['message'] ?? widget.t('photoAnalysisError'));
      }
      if (!mounted) return;
      setState(() => _photoDiagnosis = data);
    } catch (error) {
      if (!mounted) return;
      final message = error.toString().replaceFirst('Exception: ', '');
      setState(() => _photoError = error is TimeoutException
          ? widget.t('photoTimeout')
          : message.contains('SocketException') ||
                  message.contains('Failed host lookup') ||
                  message.contains('Connection refused')
              ? widget.t('photoBackendError')
              : message);
    } finally {
      if (mounted) setState(() => _analyzingPhoto = false);
    }
  }

  String get _cropTranslationKey => 'crop_$_crop';

  void _analyze() {
    if (_selectedSymptoms.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.t('selectSymptom'))),
      );
      return;
    }

    setState(() => _advice = _buildAdvice());
  }

  _CropAdvice _buildAdvice() {
    final symptoms = _selectedSymptoms;

    if ((symptoms.contains('spots') && symptoms.contains('yellowing')) ||
        symptoms.contains('whiteGrowth')) {
      return const _CropAdvice('cause_leafDisease', [
        'step_inspect',
        'step_remove',
        'step_monitor',
        'step_expert',
      ]);
    }
    if (symptoms.contains('curling') && symptoms.contains('sticky')) {
      return const _CropAdvice('cause_suckingPests', [
        'step_inspect',
        'step_monitor',
        'step_expert',
      ]);
    }
    if (symptoms.contains('holes') || symptoms.contains('insects')) {
      return const _CropAdvice('cause_pestDamage', [
        'step_inspect',
        'step_remove',
        'step_monitor',
        'step_expert',
      ]);
    }
    if (symptoms.contains('wilting') && _soilState == 'dry') {
      return const _CropAdvice('cause_waterStress', [
        'step_water',
        'step_monitor',
        'step_expert',
      ]);
    }
    if ((symptoms.contains('wilting') || symptoms.contains('yellowing')) &&
        _soilState == 'wet') {
      return const _CropAdvice('cause_waterlogging', [
        'step_drain',
        'step_monitor',
        'step_expert',
      ]);
    }
    if (symptoms.contains('yellowing')) {
      return const _CropAdvice('cause_yellowLeaves', [
        'step_inspect',
        'step_water',
        'step_monitor',
        'step_expert',
      ]);
    }
    if (symptoms.contains('curling')) {
      return const _CropAdvice('cause_curling', [
        'step_inspect',
        'step_monitor',
        'step_expert',
      ]);
    }
    if (symptoms.contains('stunted')) {
      return const _CropAdvice('cause_growthStress', [
        'step_inspect',
        'step_water',
        'step_monitor',
        'step_expert',
      ]);
    }
    return const _CropAdvice('cause_unclear', [
      'step_inspect',
      'step_monitor',
      'step_expert',
    ]);
  }

  void _reset() {
    setState(() {
      _selectedSymptoms.clear();
      _soilState = 'normal';
      _advice = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    return Scaffold(
      appBar: AppBar(title: Text(t('cropDoctor'))),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Card(
            color: const Color(0xFFE3F2E5),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.health_and_safety_outlined, color: Colors.green, size: 28),
                  const SizedBox(width: 12),
                  Expanded(child: Text(t('cropDoctorIntro'))),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            value: _crop,
            decoration: InputDecoration(
              labelText: t('cropLabel'),
              border: const OutlineInputBorder(),
            ),
            items: _crops
                .map((crop) => DropdownMenuItem(
                      value: crop,
                      child: Text(t('crop_$crop')),
                    ))
                .toList(),
            onChanged: (value) {
              if (value != null) {
                setState(() {
                  _crop = value;
                  _photoDiagnosis = null;
                });
              }
            },
          ),
          const SizedBox(height: 16),
          _photoCard(t),
          const SizedBox(height: 18),
          Text(t('photoContextTitle'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text(t('photoContextNote'), style: const TextStyle(color: Colors.black54)),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            value: _soilState,
            decoration: InputDecoration(
              labelText: t('soilState'),
              border: const OutlineInputBorder(),
            ),
            items: ['dry', 'normal', 'wet']
                .map((state) => DropdownMenuItem(
                      value: state,
                      child: Text(t('soil_$state')),
                    ))
                .toList(),
            onChanged: (value) {
              if (value != null) setState(() => _soilState = value);
            },
          ),
          const SizedBox(height: 20),
          Text(t('symptomPrompt'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: _symptoms.map((symptom) {
              final selected = _selectedSymptoms.contains(symptom);
              return FilterChip(
                label: Text(t('symptom_$symptom')),
                selected: selected,
                onSelected: (value) => setState(() {
                  if (value) {
                    _selectedSymptoms.add(symptom);
                  } else {
                    _selectedSymptoms.remove(symptom);
                  }
                  _advice = null;
                }),
              );
            }).toList(),
          ),
          const SizedBox(height: 18),
          SizedBox(
            height: 52,
            child: FilledButton.icon(
              onPressed: _analyze,
              icon: const Icon(Icons.search_rounded),
              label: Text(t('analyzeSymptoms')),
            ),
          ),
          if (_advice != null) ...[
            const SizedBox(height: 18),
            _resultCard(t, _advice!),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _reset,
                icon: const Icon(Icons.refresh),
                label: Text(t('resetSymptoms')),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _photoCard(String Function(String) t) {
    final diagnosis = _photoDiagnosis;
    final predictions = (diagnosis?['predictions'] as List?) ?? const [];
    final cropSupported = diagnosis?['selected_crop_supported'] == true;
    final cropMatch = diagnosis?['top_prediction_matches_selected_crop'] == true;

    return Card(
      clipBehavior: Clip.antiAlias,
      color: const Color(0xFFF0F6EC),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.photo_camera_outlined, color: Colors.green, size: 25),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(t('photoTitle'),
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(t('photoInstructions')),
            if (_photo != null) ...[
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.file(
                  File(_photo!.path),
                  height: 220,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Container(
                    height: 140,
                    alignment: Alignment.center,
                    color: Colors.white,
                    child: Text(t('photoPreviewError')),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _analyzingPhoto ? null : () => _pickPhoto(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: Text(t('takePhoto')),
                ),
                OutlinedButton.icon(
                  onPressed: _analyzingPhoto ? null : () => _pickPhoto(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: Text(t('choosePhoto')),
                ),
              ],
            ),
            if (_photo != null) ...[
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: _analyzingPhoto ? null : _analyzePhoto,
                icon: _analyzingPhoto
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.biotech_outlined),
                label: Text(_analyzingPhoto ? t('photoAnalyzing') : t('analyzePhoto')),
              ),
            ],
            if (_photoError != null) ...[
              const SizedBox(height: 10),
              Text(_photoError!, style: const TextStyle(color: Colors.red, fontSize: 13)),
            ],
            if (_analyzingPhoto) ...[
              const SizedBox(height: 8),
              Text(t('photoFirstRun'),
                  style: const TextStyle(color: Colors.black54, fontSize: 12)),
            ],
            if (diagnosis != null) ...[
              const Divider(height: 26),
              Text(t('photoResultsTitle'),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(t('photoScoreNote'),
                  style: const TextStyle(fontSize: 12, color: Colors.black54)),
              if (!cropSupported) ...[
                const SizedBox(height: 10),
                _notice(t('photoUnsupportedCrop')),
              ] else if (!cropMatch) ...[
                const SizedBox(height: 10),
                _notice(t('photoCropMismatch')),
              ],
              const SizedBox(height: 10),
              ...predictions.asMap().entries.map((entry) {
                final prediction = Map<String, dynamic>.from(entry.value as Map);
                final rank = entry.key + 1;
                final condition = (prediction['condition'] ?? '').toString();
                final crop = (prediction['crop'] ?? '').toString();
                final score = ((prediction['score'] as num?)?.toDouble() ?? 0) * 100;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 15,
                          backgroundColor: const Color(0xFFE3F2E5),
                          child: Text('$rank', style: const TextStyle(color: Colors.green)),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(condition,
                                  style: const TextStyle(fontWeight: FontWeight.w600)),
                              Text(crop, style: const TextStyle(color: Colors.black54)),
                            ],
                          ),
                        ),
                        Text('${score.toStringAsFixed(0)}%',
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                );
              }),
              if (predictions.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(t('photoNextCheckTitle'),
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 5),
                Text(t('photoAction_${predictions.first['family']}')),
              ],
              const SizedBox(height: 10),
              _notice(t('photoDisclaimer')),
            ],
          ],
        ),
      ),
    );
  }

  Widget _notice(String message) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF4D6),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(message, style: const TextStyle(fontSize: 13)),
      );

  Widget _resultCard(String Function(String) t, _CropAdvice advice) {
    return Card(
      color: const Color(0xFFF0F6EC),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(t('possibleIssue'), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text('${t('resultFor')} ${t(_cropTranslationKey)}'),
            const SizedBox(height: 8),
            Text(t(advice.causeKey), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            const Divider(height: 24),
            Text(t('nextChecks'), style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            ...advice.steps.map((step) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.check_circle_outline, color: Colors.green, size: 20),
                      const SizedBox(width: 8),
                      Expanded(child: Text(t(step))),
                    ],
                  ),
                )),
            const Divider(height: 20),
            Text(t('guideDisclaimer'), style: const TextStyle(fontSize: 12, color: Colors.black54)),
          ],
        ),
      ),
    );
  }
}

class _CropAdvice {
  final String causeKey;
  final List<String> steps;

  const _CropAdvice(this.causeKey, this.steps);
}


const Map<String, Map<String, String>> cropDoctorTranslations = {
  'en': {
    'cropDoctorIntro': 'Choose the crop and symptoms you see. This guide offers general checks, not a confirmed diagnosis.',
    'photoTitle': 'Check a crop leaf photo', 'photoInstructions': 'Photograph one affected leaf in daylight. Keep it in focus, fill the frame with the leaf, and avoid shadows. The photo is sent to your Flask backend for analysis and is not saved in the farm database.', 'takePhoto': 'Take photo', 'choosePhoto': 'Choose from gallery', 'analyzePhoto': 'Analyze photo', 'photoAnalyzing': 'Analyzing photo…', 'photoFirstRun': 'The first analysis may take longer while the model downloads to the computer running Flask.', 'photoCaptureError': 'Could not open the camera or photo gallery. Try again.', 'photoBackendError': 'Cannot reach Flask. Keep the backend running and check the app’s API address.', 'photoAnalysisError': 'Photo analysis could not finish. Please try again.', 'photoTimeout': 'Photo analysis took too long. Check the backend and try again.', 'photoPreviewError': 'Could not display this photo.', 'photoResultsTitle': 'Visual matches to check', 'photoScoreNote': 'Ranked model scores help compare these candidates; they are not probabilities.', 'photoUnsupportedCrop': 'This model does not cover the selected crop. Treat its suggestions as unreliable.', 'photoCropMismatch': 'The strongest visual match names a different crop. Retake a close leaf photo and check the crop selection.', 'photoNextCheckTitle': 'Useful next check', 'photoDisclaimer': 'Photo screening covers 38 leaf conditions across 14 crops. It can miss local diseases, pests, nutrient problems, roots, or water stress. Confirm the cause locally before applying any treatment.', 'photoContextTitle': 'Add field context', 'photoContextNote': 'Crop, soil moisture, and visible symptoms help you cross-check the photo result. The image model itself only analyzes the photo.', 'photoAction_healthy': 'The photo looks closest to a healthy leaf. If you still see damage, photograph the affected area close up and use the symptom guide below.', 'photoAction_viral': 'Check whether new leaves are distorted and look for insects on several plants. Ask a local agriculture officer before removing plants or spraying; a photo cannot confirm a virus.', 'photoAction_bacterial': 'Compare several affected and healthy plants, note how spots spread, and clean tools between plants. Confirm locally before spraying.', 'photoAction_pest': 'Look closely under leaves for insects, eggs, or webbing. Identify the pest before deciding on any control.', 'photoAction_fungal_or_leaf_spot': 'Check both sides of leaves on several plants and note whether spots are spreading. Avoid wetting foliage where practical; confirm the disease locally before treatment.',
    'cropLabel': 'Crop',
    'crop_rice': 'Rice', 'crop_wheat': 'Wheat', 'crop_potato': 'Potato', 'crop_tomato': 'Tomato', 'crop_maize': 'Maize', 'crop_cotton': 'Cotton', 'crop_other': 'Other',
    'soilState': 'Soil moisture near the roots', 'soil_dry': 'Dry', 'soil_normal': 'Moist', 'soil_wet': 'Very wet / standing water',
    'symptomPrompt': 'Select all symptoms you can see',
    'symptom_spots': 'Leaf spots', 'symptom_yellowing': 'Yellow leaves', 'symptom_wilting': 'Wilting', 'symptom_curling': 'Curled leaves', 'symptom_holes': 'Holes or chewed edges', 'symptom_insects': 'Insects visible', 'symptom_sticky': 'Sticky residue', 'symptom_stunted': 'Slow or stunted growth', 'symptom_whiteGrowth': 'White powdery coating',
    'analyzeSymptoms': 'Get guidance', 'selectSymptom': 'Select at least one symptom first.', 'resetSymptoms': 'Start over',
    'possibleIssue': 'Possible issue', 'resultFor': 'For', 'nextChecks': 'Suggested checks',
    'cause_leafDisease': 'A leaf disease may be present', 'cause_suckingPests': 'Sap-sucking pests may be present', 'cause_pestDamage': 'Pest feeding may be present', 'cause_waterStress': 'Wilting may be related to dry soil', 'cause_waterlogging': 'Too much water or root stress may be involved', 'cause_yellowLeaves': 'Yellowing can have several causes', 'cause_curling': 'Leaf curling can have several causes', 'cause_growthStress': 'Several stresses can slow plant growth', 'cause_unclear': 'These symptoms do not point to one clear cause',
    'step_inspect': 'Check both sides of leaves on several plants. Look for insects, webbing, and how spots change.', 'step_remove': 'Remove only badly affected fallen leaves; avoid stripping healthy foliage.', 'step_water': 'Check moisture below the surface. If dry, water the root zone; avoid keeping soil soggy.', 'step_drain': 'Check drainage and standing water; improve drainage where practical.', 'step_monitor': 'Mark a small affected patch and check whether symptoms spread over the next few days.', 'step_expert': 'Take clear photos and a sample to a local agriculture officer or KVK before using pesticide or fertilizer.',
    'guideDisclaimer': 'This is a symptom-based guide, not an AI image diagnosis. Confirm the cause locally before treatment.',
  },
  'bn': {
    'cropDoctorIntro': 'ফসল ও দেখা লক্ষণ বেছে নিন। এটি সাধারণ পরামর্শ দেয়, নিশ্চিত রোগ নির্ণয় নয়।',
    'photoTitle': 'ফসলের পাতার ছবি পরীক্ষা করুন', 'photoInstructions': 'দিনের আলোতে আক্রান্ত একটি পাতার পরিষ্কার ছবি তুলুন। পাতায় ফোকাস রাখুন, ফ্রেমে পাতাটি বড় করে নিন এবং ছায়া এড়ান। ছবিটি Flask ব্যাকএন্ডে বিশ্লেষণের জন্য যাবে, খামারের ডেটাবেসে রাখা হবে না।', 'takePhoto': 'ছবি তুলুন', 'choosePhoto': 'গ্যালারি থেকে নিন', 'analyzePhoto': 'ছবি বিশ্লেষণ', 'photoAnalyzing': 'ছবি বিশ্লেষণ হচ্ছে…', 'photoFirstRun': 'প্রথমবার বিশ্লেষণে Flask চালানো কম্পিউটারে মডেল ডাউনলোড হওয়ায় বেশি সময় লাগতে পারে।', 'photoCaptureError': 'ক্যামেরা বা গ্যালারি খোলা যায়নি। আবার চেষ্টা করুন।', 'photoBackendError': 'Flask-এর সঙ্গে সংযোগ হচ্ছে না। ব্যাকএন্ড চালু আছে এবং অ্যাপের API ঠিক আছে কি না দেখুন।', 'photoAnalysisError': 'ছবি বিশ্লেষণ শেষ হয়নি। আবার চেষ্টা করুন।', 'photoTimeout': 'ছবি বিশ্লেষণে বেশি সময় লাগছে। ব্যাকএন্ড দেখে আবার চেষ্টা করুন।', 'photoPreviewError': 'ছবিটি দেখানো যায়নি।', 'photoResultsTitle': 'ছবির সম্ভাব্য মিল', 'photoScoreNote': 'মডেলের স্কোর সম্ভাব্য ফল তুলনা করতে সাহায্য করে; এটি রোগের সম্ভাবনা নয়।', 'photoUnsupportedCrop': 'এই মডেলে বেছে নেওয়া ফসল নেই। এর পরামর্শ নির্ভরযোগ্য ধরে নেবেন না।', 'photoCropMismatch': 'ছবির সবচেয়ে বেশি মিল অন্য ফসলের সঙ্গে। পাতার কাছ থেকে আবার ছবি তুলুন এবং ফসলের নাম ঠিক আছে কি না দেখুন।', 'photoNextCheckTitle': 'এরপর যা পরীক্ষা করবেন', 'photoDisclaimer': 'ছবি পরীক্ষা ১৪টি ফসলের ৩৮টি পাতার অবস্থা চেনে। স্থানীয় রোগ, পোকা, পুষ্টির সমস্যা, শিকড় বা পানির সমস্যা বাদ পড়তে পারে। কোনো চিকিৎসার আগে স্থানীয়ভাবে কারণ নিশ্চিত করুন।', 'photoContextTitle': 'খেতের আরও তথ্য দিন', 'photoContextNote': 'ফসল, মাটির আর্দ্রতা ও দেখা লক্ষণ দিয়ে ছবির ফল মিলিয়ে দেখুন। ছবির মডেল শুধু ছবিটিই বিশ্লেষণ করে।', 'photoAction_healthy': 'ছবিটি সুস্থ পাতার সঙ্গে বেশি মেলে। তবু ক্ষতি দেখা গেলে আক্রান্ত অংশের কাছ থেকে ছবি তুলুন এবং নিচের লক্ষণ নির্দেশিকা ব্যবহার করুন।', 'photoAction_viral': 'নতুন পাতা বিকৃত কি না এবং কয়েকটি গাছে পোকা আছে কি না দেখুন। গাছ তুলবেন বা স্প্রে করবেন না—আগে স্থানীয় কৃষি আধিকারিকের পরামর্শ নিন। ছবি দিয়ে ভাইরাস নিশ্চিত করা যায় না।', 'photoAction_bacterial': 'কয়েকটি আক্রান্ত ও সুস্থ গাছ তুলনা করুন, দাগ ছড়াচ্ছে কি না লিখে রাখুন এবং গাছের মাঝে যন্ত্র পরিষ্কার করুন। স্প্রে করার আগে স্থানীয়ভাবে নিশ্চিত করুন।', 'photoAction_pest': 'পাতার নিচে পোকা, ডিম বা জাল ভালো করে দেখুন। নিয়ন্ত্রণের সিদ্ধান্তের আগে পোকা শনাক্ত করুন।', 'photoAction_fungal_or_leaf_spot': 'কয়েকটি গাছের পাতার দুই দিক দেখুন এবং দাগ বাড়ছে কি না লিখে রাখুন। সম্ভব হলে পাতায় জল দেবেন না; চিকিৎসার আগে স্থানীয়ভাবে রোগ নিশ্চিত করুন।',
    'cropLabel': 'ফসল',
    'crop_rice': 'ধান', 'crop_wheat': 'গম', 'crop_potato': 'আলু', 'crop_tomato': 'টমেটো', 'crop_maize': 'ভুট্টা', 'crop_cotton': 'তুলা', 'crop_other': 'অন্যান্য',
    'soilState': 'গোড়ার মাটির আর্দ্রতা', 'soil_dry': 'শুকনো', 'soil_normal': 'আর্দ্র', 'soil_wet': 'খুব ভেজা / পানি জমে আছে',
    'symptomPrompt': 'যে লক্ষণগুলি দেখা যাচ্ছে সব বেছে নিন',
    'symptom_spots': 'পাতায় দাগ', 'symptom_yellowing': 'পাতা হলুদ', 'symptom_wilting': 'গাছ নেতিয়ে পড়া', 'symptom_curling': 'পাতা কুঁকড়ানো', 'symptom_holes': 'পাতায় ছিদ্র বা কাটা দাগ', 'symptom_insects': 'পোকা দেখা যাচ্ছে', 'symptom_sticky': 'আঠালো পদার্থ', 'symptom_stunted': 'গাছের বৃদ্ধি কম', 'symptom_whiteGrowth': 'সাদা গুঁড়োর মতো আস্তরণ',
    'analyzeSymptoms': 'পরামর্শ দেখুন', 'selectSymptom': 'আগে অন্তত একটি লক্ষণ বেছে নিন।', 'resetSymptoms': 'আবার শুরু করুন',
    'possibleIssue': 'সম্ভাব্য সমস্যা', 'resultFor': 'ফসল', 'nextChecks': 'যা পরীক্ষা করবেন',
    'cause_leafDisease': 'পাতার রোগ হতে পারে', 'cause_suckingPests': 'রস-চোষা পোকা থাকতে পারে', 'cause_pestDamage': 'পোকার ক্ষতি হতে পারে', 'cause_waterStress': 'শুকনো মাটির কারণে গাছ নেতিয়ে পড়তে পারে', 'cause_waterlogging': 'অতিরিক্ত পানি বা শিকড়ের সমস্যা হতে পারে', 'cause_yellowLeaves': 'পাতা হলুদ হওয়ার একাধিক কারণ থাকতে পারে', 'cause_curling': 'পাতা কুঁকড়ানোর একাধিক কারণ থাকতে পারে', 'cause_growthStress': 'বিভিন্ন চাপে গাছের বৃদ্ধি কমতে পারে', 'cause_unclear': 'এই লক্ষণগুলি থেকে একটি নির্দিষ্ট কারণ বোঝা যাচ্ছে না',
    'step_inspect': 'কয়েকটি গাছের পাতার দুই দিক দেখুন। পোকা, জাল এবং দাগের পরিবর্তন খেয়াল করুন।', 'step_remove': 'শুধু খুব আক্রান্ত ঝরে পড়া পাতা সরান; সুস্থ পাতা বেশি কাটবেন না।', 'step_water': 'উপরের মাটির নিচে আর্দ্রতা দেখুন। শুকনো হলে গোড়ায় জল দিন; মাটি জলমগ্ন রাখবেন না।', 'step_drain': 'পানি জমে আছে কি না দেখুন; সম্ভব হলে নিষ্কাশনের ব্যবস্থা করুন।', 'step_monitor': 'আক্রান্ত ছোট অংশটি চিহ্নিত করে কয়েক দিন লক্ষণ বাড়ছে কি না দেখুন।', 'step_expert': 'কীটনাশক বা সার ব্যবহারের আগে ছবি ও নমুনা স্থানীয় কৃষি আধিকারিক বা কৃষি কেন্দ্রে দেখান।',
    'guideDisclaimer': 'এটি লক্ষণভিত্তিক সাধারণ পরামর্শ, ছবির AI রোগ নির্ণয় নয়। চিকিৎসার আগে স্থানীয়ভাবে কারণ নিশ্চিত করুন।',
  },
  'hi': {
    'cropDoctorIntro': 'फसल और दिख रहे लक्षण चुनें। यह सामान्य सलाह है, पक्की बीमारी की पहचान नहीं।',
    'photoTitle': 'फसल की पत्ती की फोटो जाँचें', 'photoInstructions': 'दिन की रोशनी में प्रभावित पत्ती की साफ फोटो लें। पत्ती पर फोकस करें, उसे फ्रेम में बड़ा रखें और छाया से बचें। फोटो विश्लेषण के लिए आपके Flask बैकएंड को भेजी जाएगी, खेत के डेटाबेस में सेव नहीं होगी।', 'takePhoto': 'फोटो लें', 'choosePhoto': 'गैलरी से चुनें', 'analyzePhoto': 'फोटो जाँचें', 'photoAnalyzing': 'फोटो जाँची जा रही है…', 'photoFirstRun': 'पहली जाँच में Flask वाले कंप्यूटर पर मॉडल डाउनलोड होने के कारण अधिक समय लग सकता है।', 'photoCaptureError': 'कैमरा या गैलरी नहीं खुली। फिर से कोशिश करें।', 'photoBackendError': 'Flask से कनेक्शन नहीं हो रहा। बैकएंड चालू रखें और ऐप का API पता जाँचें।', 'photoAnalysisError': 'फोटो जाँच पूरी नहीं हुई। फिर से कोशिश करें।', 'photoTimeout': 'फोटो जाँच में बहुत समय लगा। बैकएंड जाँचकर फिर कोशिश करें।', 'photoPreviewError': 'फोटो दिखाई नहीं जा सकी।', 'photoResultsTitle': 'फोटो से मिले संभावित मिलान', 'photoScoreNote': 'मॉडल स्कोर विकल्पों की तुलना करते हैं; ये बीमारी की संभावना नहीं हैं।', 'photoUnsupportedCrop': 'यह मॉडल चुनी गई फसल को नहीं पहचानता। इसके सुझावों पर भरोसा न करें।', 'photoCropMismatch': 'फोटो का सबसे मजबूत मिलान दूसरी फसल से है। पत्ती की पास से फोटो लें और चुनी फसल जाँचें।', 'photoNextCheckTitle': 'अब यह जाँचें', 'photoDisclaimer': 'फोटो जाँच 14 फसलों की 38 पत्ती स्थितियों तक सीमित है। स्थानीय रोग, कीट, पोषण, जड़ या पानी की समस्या छूट सकती है। कोई उपचार करने से पहले स्थानीय रूप से कारण पक्का करें।', 'photoContextTitle': 'खेत की जानकारी जोड़ें', 'photoContextNote': 'फसल, मिट्टी की नमी और दिख रहे लक्षणों से फोटो परिणाम को मिलाकर देखें। फोटो मॉडल केवल तस्वीर जाँचता है।', 'photoAction_healthy': 'फोटो स्वस्थ पत्ती से सबसे अधिक मिलती है। फिर भी नुकसान दिखे तो प्रभावित हिस्से की पास से फोटो लें और नीचे लक्षण मार्गदर्शिका देखें।', 'photoAction_viral': 'कई पौधों में नई पत्तियों का मुड़ना और कीड़े देखें। पौधे हटाने या छिड़काव से पहले स्थानीय कृषि अधिकारी से पूछें; फोटो से वायरस पक्का नहीं होता।', 'photoAction_bacterial': 'कई प्रभावित और स्वस्थ पौधों की तुलना करें, धब्बे फैल रहे हैं या नहीं लिखें और पौधों के बीच औजार साफ करें। छिड़काव से पहले स्थानीय पुष्टि करें।', 'photoAction_pest': 'पत्तियों के नीचे कीड़े, अंडे या जाले ध्यान से देखें। नियंत्रण तय करने से पहले कीट पहचानें।', 'photoAction_fungal_or_leaf_spot': 'कई पौधों की पत्तियों के दोनों तरफ देखें और धब्बों का फैलाव लिखें। संभव हो तो पत्तियों को गीला करने से बचें; उपचार से पहले स्थानीय रूप से बीमारी की पुष्टि करें।',
    'cropLabel': 'फसल',
    'crop_rice': 'धान', 'crop_wheat': 'गेहूँ', 'crop_potato': 'आलू', 'crop_tomato': 'टमाटर', 'crop_maize': 'मक्का', 'crop_cotton': 'कपास', 'crop_other': 'अन्य',
    'soilState': 'जड़ों के पास मिट्टी की नमी', 'soil_dry': 'सूखी', 'soil_normal': 'नम', 'soil_wet': 'बहुत गीली / पानी जमा',
    'symptomPrompt': 'दिख रहे सभी लक्षण चुनें',
    'symptom_spots': 'पत्तियों पर धब्बे', 'symptom_yellowing': 'पीली पत्तियाँ', 'symptom_wilting': 'मुरझाना', 'symptom_curling': 'मुड़ी पत्तियाँ', 'symptom_holes': 'छेद या कुतरे किनारे', 'symptom_insects': 'कीड़े दिख रहे हैं', 'symptom_sticky': 'चिपचिपा पदार्थ', 'symptom_stunted': 'धीमी या रुकी बढ़त', 'symptom_whiteGrowth': 'सफेद पाउडर जैसी परत',
    'analyzeSymptoms': 'सलाह देखें', 'selectSymptom': 'पहले कम से कम एक लक्षण चुनें।', 'resetSymptoms': 'फिर से शुरू करें',
    'possibleIssue': 'संभावित समस्या', 'resultFor': 'फसल', 'nextChecks': 'जाँच के सुझाव',
    'cause_leafDisease': 'पत्तियों की बीमारी हो सकती है', 'cause_suckingPests': 'रस चूसने वाले कीट हो सकते हैं', 'cause_pestDamage': 'कीटों से नुकसान हो सकता है', 'cause_waterStress': 'सूखी मिट्टी से पौधा मुरझा सकता है', 'cause_waterlogging': 'ज्यादा पानी या जड़ों की समस्या हो सकती है', 'cause_yellowLeaves': 'पत्तियाँ पीली होने के कई कारण हो सकते हैं', 'cause_curling': 'पत्तियाँ मुड़ने के कई कारण हो सकते हैं', 'cause_growthStress': 'कई तरह के तनाव से बढ़त धीमी हो सकती है', 'cause_unclear': 'इन लक्षणों से एक स्पष्ट कारण पता नहीं चलता',
    'step_inspect': 'कई पौधों की पत्तियों के दोनों तरफ देखें। कीड़े, जाले और धब्बों में बदलाव नोट करें।', 'step_remove': 'केवल बहुत प्रभावित गिरी हुई पत्तियाँ हटाएँ; स्वस्थ पत्तियाँ अधिक न तोड़ें।', 'step_water': 'ऊपरी मिट्टी के नीचे नमी जाँचें। सूखी हो तो जड़ों में पानी दें; मिट्टी को जलभराव में न रखें।', 'step_drain': 'पानी जमा है या नहीं देखें; संभव हो तो निकासी सुधारें।', 'step_monitor': 'छोटे प्रभावित हिस्से को चिन्हित करें और अगले कुछ दिनों तक फैलाव देखें।', 'step_expert': 'कीटनाशक या खाद देने से पहले साफ फोटो और नमूना स्थानीय कृषि अधिकारी या KVK को दिखाएँ।',
    'guideDisclaimer': 'यह लक्षणों पर आधारित सामान्य सलाह है, AI फोटो जाँच नहीं। उपचार से पहले स्थानीय विशेषज्ञ से कारण की पुष्टि करें।',
  },
};
