import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

class CropDoctorScreen extends StatefulWidget {
  final String Function(String) t;
  final String language;

  const CropDoctorScreen({
    super.key,
    required this.t,
    required this.language,
  });

  @override
  State<CropDoctorScreen> createState() => _CropDoctorScreenState();
}

class _CropDoctorScreenState extends State<CropDoctorScreen> {
  static const _crops = [
    'rice',
    'wheat',
    'potato',
    'tomato',
    'maize',
    'cotton',
    'other',
  ];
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
  final TextEditingController _cropStageController = TextEditingController();
  Map<String, dynamic>? _symptomAdvice;
  Map<String, dynamic>? _photoAdvice;
  bool _loadingSymptomAdvice = false;
  bool _loadingPhotoAdvice = false;
  String? _symptomAdviceError;
  String? _photoAdviceError;
  int _photoAdviceRequestId = 0;
  final ImagePicker _imagePicker = ImagePicker();
  XFile? _photo;
  Map<String, dynamic>? _photoDiagnosis;
  int _selectedPredictionIndex = 0;
  bool _analyzingPhoto = false;
  String? _photoError;

  @override
  void initState() {
    super.initState();
    unawaited(_recoverLostPhoto());
  }

  @override
  void dispose() {
    _cropStageController.dispose();
    super.dispose();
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
        _photoAdvice = null;
        _photoAdviceError = null;
        _photoAdviceRequestId++;
        _selectedPredictionIndex = 0;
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
      _photoAdvice = null;
      _photoAdviceError = null;
      _photoAdviceRequestId++;
      _selectedPredictionIndex = 0;
    });

    try {
      final request =
          http.MultipartRequest(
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
      final predictions = (data['predictions'] as List?) ?? const [];
      if (predictions.isNotEmpty) {
        await _loadPhotoAdvice(
          Map<String, dynamic>.from(predictions.first as Map),
        );
      }
    } catch (error) {
      if (!mounted) return;
      final message = error.toString().replaceFirst('Exception: ', '');
      setState(
        () => _photoError = error is TimeoutException
            ? widget.t('photoTimeout')
            : message.contains('SocketException') ||
                  message.contains('Failed host lookup') ||
                  message.contains('Connection refused')
            ? widget.t('photoBackendError')
            : message,
      );
    } finally {
      if (mounted) setState(() => _analyzingPhoto = false);
    }
  }

  Future<Map<String, dynamic>> _requestAdvice({
    Map<String, dynamic>? diagnosis,
  }) async {
    final response = await http
        .post(
          Uri.parse('http://10.0.2.2:5000/api/crop/field-advice'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'crop': _crop,
            'soil_state': _soilState,
            'symptoms': _selectedSymptoms.toList(),
            'crop_stage': _cropStageController.text.trim(),
            'language': widget.language,
            if (diagnosis != null) 'diagnosis': diagnosis,
          }),
        )
        .timeout(const Duration(minutes: 2));
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = (data['message'] ?? '').toString();
      throw Exception(
        message.contains('Ollama')
            ? widget.t('localAiSetup')
            : message.isEmpty
            ? widget.t('fieldAdviceError')
            : message,
      );
    }
    return data;
  }

  Future<void> _analyze() async {
    if (_selectedSymptoms.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(widget.t('selectSymptom'))));
      return;
    }

    setState(() {
      _loadingSymptomAdvice = true;
      _symptomAdvice = null;
      _symptomAdviceError = null;
    });
    try {
      final advice = await _requestAdvice();
      if (mounted) setState(() => _symptomAdvice = advice);
    } catch (error) {
      if (mounted) {
        setState(() => _symptomAdviceError = _adviceErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _loadingSymptomAdvice = false);
    }
  }

  String _adviceErrorMessage(Object error) {
    final message = error.toString().replaceFirst('Exception: ', '');
    if (error is TimeoutException) return widget.t('fieldAdviceTimeout');
    if (message.contains('SocketException') ||
        message.contains('Failed host lookup') ||
        message.contains('Connection refused')) {
      return widget.t('photoBackendError');
    }
    return message;
  }

  Future<void> _loadPhotoAdvice(Map<String, dynamic> prediction) async {
    if (!mounted) return;
    final requestId = ++_photoAdviceRequestId;
    setState(() {
      _loadingPhotoAdvice = true;
      _photoAdvice = null;
      _photoAdviceError = null;
    });
    try {
      final advice = await _requestAdvice(
        diagnosis: {
          'crop': prediction['crop'],
          'condition': prediction['condition'],
          'guidance_key': prediction['guidance_key'],
          'score': prediction['score'],
        },
      );
      if (mounted && requestId == _photoAdviceRequestId) {
        setState(() => _photoAdvice = advice);
      }
    } catch (error) {
      if (mounted && requestId == _photoAdviceRequestId) {
        setState(() => _photoAdviceError = _adviceErrorMessage(error));
      }
    } finally {
      if (mounted && requestId == _photoAdviceRequestId) {
        setState(() => _loadingPhotoAdvice = false);
      }
    }
  }

  void _reset() {
    setState(() {
      _selectedSymptoms.clear();
      _soilState = 'normal';
      _symptomAdvice = null;
      _symptomAdviceError = null;
      _photoAdvice = null;
      _photoAdviceError = null;
      _cropStageController.clear();
      _photoAdviceRequestId++;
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
                  const Icon(
                    Icons.health_and_safety_outlined,
                    color: Colors.green,
                    size: 28,
                  ),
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
                .map(
                  (crop) => DropdownMenuItem(
                    value: crop,
                    child: Text(t('crop_$crop')),
                  ),
                )
                .toList(),
            onChanged: (value) {
              if (value != null) {
                setState(() {
                  _crop = value;
                  _photoDiagnosis = null;
                  _photoAdvice = null;
                  _photoAdviceError = null;
                  _symptomAdvice = null;
                  _symptomAdviceError = null;
                  _photoAdviceRequestId++;
                  _selectedPredictionIndex = 0;
                });
              }
            },
          ),
          const SizedBox(height: 16),
          _photoCard(t),
          const SizedBox(height: 18),
          Text(
            t('photoContextTitle'),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            t('photoContextNote'),
            style: const TextStyle(color: Colors.black54),
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            value: _soilState,
            decoration: InputDecoration(
              labelText: t('soilState'),
              border: const OutlineInputBorder(),
            ),
            items: ['dry', 'normal', 'wet']
                .map(
                  (state) => DropdownMenuItem(
                    value: state,
                    child: Text(t('soil_$state')),
                  ),
                )
                .toList(),
            onChanged: (value) {
              if (value != null) {
                setState(() {
                  _soilState = value;
                  _symptomAdvice = null;
                  _symptomAdviceError = null;
                  _photoAdvice = null;
                  _photoAdviceError = null;
                  _photoAdviceRequestId++;
                });
              }
            },
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _cropStageController,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: t('cropStageLabel'),
              hintText: t('cropStageHint'),
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {
              _symptomAdvice = null;
              _symptomAdviceError = null;
              _photoAdvice = null;
              _photoAdviceError = null;
              _photoAdviceRequestId++;
            }),
          ),
          const SizedBox(height: 20),
          Text(
            t('symptomPrompt'),
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
          ),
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
                  _symptomAdvice = null;
                  _symptomAdviceError = null;
                  _photoAdvice = null;
                  _photoAdviceError = null;
                  _photoAdviceRequestId++;
                }),
              );
            }).toList(),
          ),
          const SizedBox(height: 18),
          SizedBox(
            height: 52,
            child: FilledButton.icon(
              onPressed: _loadingSymptomAdvice ? null : _analyze,
              icon: _loadingSymptomAdvice
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.search_rounded),
              label: Text(
                _loadingSymptomAdvice
                    ? t('generatingAdvice')
                    : t('analyzeSymptoms'),
              ),
            ),
          ),
          if (_symptomAdviceError != null) ...[
            const SizedBox(height: 14),
            _notice(_symptomAdviceError!),
          ],
          if (_symptomAdvice != null) ...[
            const SizedBox(height: 18),
            _aiAdviceCard(t, _symptomAdvice!),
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
    final cropMatch =
        diagnosis?['top_prediction_matches_selected_crop'] == true;
    final selectedIndex = predictions.isEmpty
        ? 0
        : _selectedPredictionIndex.clamp(0, predictions.length - 1).toInt();
    final selectedPrediction = predictions.isEmpty
        ? null
        : Map<String, dynamic>.from(predictions[selectedIndex] as Map);
    final otherCropPrediction = diagnosis?['other_crop_prediction'] is Map
        ? Map<String, dynamic>.from(diagnosis!['other_crop_prediction'] as Map)
        : null;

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
                const Icon(
                  Icons.photo_camera_outlined,
                  color: Colors.green,
                  size: 25,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    t('photoTitle'),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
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
                  onPressed: _analyzingPhoto
                      ? null
                      : () => _pickPhoto(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: Text(t('takePhoto')),
                ),
                OutlinedButton.icon(
                  onPressed: _analyzingPhoto
                      ? null
                      : () => _pickPhoto(ImageSource.gallery),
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
                label: Text(
                  _analyzingPhoto ? t('photoAnalyzing') : t('analyzePhoto'),
                ),
              ),
            ],
            if (_photoError != null) ...[
              const SizedBox(height: 10),
              Text(
                _photoError!,
                style: const TextStyle(color: Colors.red, fontSize: 13),
              ),
            ],
            if (_analyzingPhoto) ...[
              const SizedBox(height: 8),
              Text(
                t('photoFirstRun'),
                style: const TextStyle(color: Colors.black54, fontSize: 12),
              ),
            ],
            if (diagnosis != null) ...[
              const Divider(height: 26),
              Text(
                t('photoResultsTitle'),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                t('photoScoreNote'),
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
              if (!cropSupported) ...[
                const SizedBox(height: 10),
                _notice(t('photoUnsupportedCrop')),
              ] else if (!cropMatch) ...[
                const SizedBox(height: 10),
                _notice(t('photoCropMismatch')),
                if (otherCropPrediction != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    '${t('photoModelTopMatch')}: ${otherCropPrediction['condition']} · ${otherCropPrediction['crop']}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ],
              if (predictions.isNotEmpty) ...[
                const SizedBox(height: 10),
                if (!cropMatch)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 7),
                    child: Text(
                      t('photoWeakMatchesTitle'),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ...predictions.asMap().entries.map((entry) {
                  final prediction = Map<String, dynamic>.from(
                    entry.value as Map,
                  );
                  final rank = entry.key + 1;
                  final condition = (prediction['condition'] ?? '').toString();
                  final crop = (prediction['crop'] ?? '').toString();
                  final score =
                      ((prediction['score'] as num?)?.toDouble() ?? 0) * 100;
                  final isSelected = entry.key == selectedIndex;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 9),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () {
                        setState(() => _selectedPredictionIndex = entry.key);
                        unawaited(_loadPhotoAdvice(prediction));
                      },
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? const Color(0xFFE3F2E5)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isSelected
                                ? Colors.green
                                : Colors.transparent,
                          ),
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 15,
                              backgroundColor: Colors.white,
                              child: Text(
                                '$rank',
                                style: const TextStyle(color: Colors.green),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    condition,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    crop,
                                    style: const TextStyle(
                                      color: Colors.black54,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              '${score.toStringAsFixed(0)}%',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
                if (selectedPrediction != null) ...[
                  const SizedBox(height: 4),
                  if (_loadingPhotoAdvice)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        children: [
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 10),
                          Expanded(child: Text(t('generatingAdvice'))),
                        ],
                      ),
                    ),
                  if (_photoAdviceError != null) ...[
                    const SizedBox(height: 12),
                    _notice(_photoAdviceError!),
                  ],
                  if (_photoAdvice != null) ...[
                    const SizedBox(height: 12),
                    _aiAdviceCard(t, _photoAdvice!),
                  ],
                  if (!_loadingPhotoAdvice && _photoAdvice == null) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => unawaited(
                          _loadPhotoAdvice(selectedPrediction),
                        ),
                        icon: const Icon(Icons.refresh),
                        label: Text(t('refreshAdvice')),
                      ),
                    ),
                  ],
                ],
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

  Widget _aiAdviceCard(
    String Function(String) t,
    Map<String, dynamic> advice,
  ) {
    final checks = (advice['field_checks'] as List? ?? const [])
        .map((item) => item.toString())
        .toList();
    final medicine = advice['medicine_advice'] is Map
        ? Map<String, dynamic>.from(advice['medicine_advice'] as Map)
        : <String, dynamic>{};
    final options = (medicine['options'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();

    return Card(
      color: const Color(0xFFF0F6EC),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t('fieldAssessmentTitle'),
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              (advice['summary'] ?? '').toString(),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            const Divider(height: 24),
            Text(
              t('fieldChecksTitle'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            ...checks.map(
              (check) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.check_circle_outline,
                      color: Colors.green,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(check)),
                  ],
                ),
              ),
            ),
            const Divider(height: 22),
            Text(
              t('medicineAdviceTitle'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text((medicine['message'] ?? '').toString()),
            if (options.isNotEmpty) ...[
              const SizedBox(height: 10),
              ...options.map(
                (option) => Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        (option['active_ingredient'] ?? '').toString(),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 3),
                      Text((option['label_scope'] ?? '').toString()),
                      const SizedBox(height: 4),
                      Text(
                        '${option['source_title'] ?? ''}: ${option['source_url'] ?? ''}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 4),
            _notice(t('adviceSafetyNote')),
          ],
        ),
      ),
    );
  }
}

const Map<String, Map<String, String>> cropDoctorTranslations = {
  'en': {
    'cropDoctorIntro': 'Add what you see in the field. Local AI will tailor checks to your crop, symptoms, soil moisture, and growth stage.',
    'photoTitle': 'Check a crop leaf photo',
    'photoInstructions': 'Photograph one affected leaf in daylight. Keep it in focus, fill the frame with the leaf, and avoid shadows. The photo is sent to your Flask backend for analysis and is not saved in the farm database.',
    'takePhoto': 'Take photo',
    'choosePhoto': 'Choose from gallery',
    'analyzePhoto': 'Analyze photo',
    'photoAnalyzing': 'Analyzing photo…',
    'photoFirstRun': 'The first analysis may take longer while the model downloads to the computer running Flask.',
    'photoCaptureError':
        'Could not open the camera or photo gallery. Try again.',
    'photoBackendError': 'Cannot reach Flask. Keep the backend running and check the app’s API address.',
    'photoAnalysisError': 'Photo analysis could not finish. Please try again.',
    'photoTimeout':
        'Photo analysis took too long. Check the backend and try again.',
    'photoPreviewError': 'Could not display this photo.',
    'photoResultsTitle': 'Visual matches to check',
    'photoScoreNote': 'Ranked model scores help compare these candidates; they are not probabilities.',
    'photoUnsupportedCrop': 'This model does not cover the selected crop. Treat its suggestions as unreliable.',
    'photoCropMismatch': 'The strongest visual match names a different crop. Retake a close leaf photo and check the crop selection.',
    'photoNextCheckTitle': 'Useful next check',
    'photoDisclaimer': 'Photo screening covers 38 leaf conditions across 14 crops. It can miss local diseases, pests, nutrient problems, roots, or water stress. Confirm the cause locally before applying any treatment.',
    'photoContextTitle': 'Add field context',
    'photoContextNote': 'The leaf classifier screens the photo. Local AI then uses its result and your field details to generate checks; this text stays on the Flask computer.',
    'photoAction_healthy': 'The photo looks closest to a healthy leaf. If you still see damage, photograph the affected area close up and use the symptom guide below.',
    'photoAction_viral': 'Check whether new leaves are distorted and look for insects on several plants. Ask a local agriculture officer before removing plants or spraying; a photo cannot confirm a virus.',
    'photoAction_bacterial': 'Compare several affected and healthy plants, note how spots spread, and clean tools between plants. Confirm locally before spraying.',
    'photoAction_pest': 'Look closely under leaves for insects, eggs, or webbing. Identify the pest before deciding on any control.',
    'photoAction_fungal_or_leaf_spot': 'Check both sides of leaves on several plants and note whether spots are spreading. Avoid wetting foliage where practical; confirm the disease locally before treatment.',
    'cropLabel': 'Crop',
    'crop_rice': 'Rice',
    'crop_wheat': 'Wheat',
    'crop_potato': 'Potato',
    'crop_tomato': 'Tomato',
    'crop_maize': 'Maize',
    'crop_cotton': 'Cotton',
    'crop_other': 'Other',
    'soilState': 'Soil moisture near the roots',
    'soil_dry': 'Dry',
    'soil_normal': 'Moist',
    'soil_wet': 'Very wet / standing water',
    'symptomPrompt': 'Select all symptoms you can see',
    'symptom_spots': 'Leaf spots',
    'symptom_yellowing': 'Yellow leaves',
    'symptom_wilting': 'Wilting',
    'symptom_curling': 'Curled leaves',
    'symptom_holes': 'Holes or chewed edges',
    'symptom_insects': 'Insects visible',
    'symptom_sticky': 'Sticky residue',
    'symptom_stunted': 'Slow or stunted growth',
    'symptom_whiteGrowth': 'White powdery coating',
    'analyzeSymptoms': 'Get guidance',
    'generatingAdvice': 'Generating field checks…',
    'fieldAdviceTimeout': 'Local AI took too long. Try again or use a smaller local model.',
    'fieldAdviceError': 'Could not generate field advice. Try again.',
    'localAiSetup': 'Start Ollama on the computer running Flask, then run: ollama pull qwen2.5:3b',
    'cropStageLabel': 'Crop growth stage (optional)',
    'cropStageHint': 'For example: flowering, fruiting, 30 days after sowing',
    'fieldAssessmentTitle': 'Field assessment',
    'fieldChecksTitle': 'Checks for this case',
    'medicineAdviceTitle': 'Medicine advice',
    'adviceSafetyNote': 'AI field checks are not a confirmed diagnosis. Medicine options are shown only when a government source matches the crop and condition. Confirm locally and follow the exact product label; never spray from a photo score alone.',
    'refreshAdvice': 'Generate checks for these field details',
    'selectSymptom': 'Select at least one symptom first.',
    'resetSymptoms': 'Start over',
    'possibleIssue': 'Possible issue',
    'resultFor': 'For',
    'nextChecks': 'Suggested checks',
    'cause_leafDisease': 'A leaf disease may be present',
    'cause_suckingPests': 'Sap-sucking pests may be present',
    'cause_pestDamage': 'Pest feeding may be present',
    'cause_waterStress': 'Wilting may be related to dry soil',
    'cause_waterlogging': 'Too much water or root stress may be involved',
    'cause_yellowLeaves': 'Yellowing can have several causes',
    'cause_curling': 'Leaf curling can have several causes',
    'cause_growthStress': 'Several stresses can slow plant growth',
    'cause_unclear': 'These symptoms do not point to one clear cause',
    'step_inspect': 'Check both sides of leaves on several plants. Look for insects, webbing, and how spots change.',
    'step_remove': 'Remove only badly affected fallen leaves; avoid stripping healthy foliage.',
    'step_water': 'Check moisture below the surface. If dry, water the root zone; avoid keeping soil soggy.',
    'step_drain':
        'Check drainage and standing water; improve drainage where practical.',
    'step_monitor': 'Mark a small affected patch and check whether symptoms spread over the next few days.',
    'step_expert': 'Take clear photos and a sample to a local agriculture officer or KVK before using pesticide or fertilizer.',
    'guideDisclaimer': 'This is a symptom-based guide, not an AI image diagnosis. Confirm the cause locally before treatment.',
  },
  'bn': {
    'cropDoctorIntro': 'খেতে যা দেখছেন তা জানান। স্থানীয় AI ফসল, লক্ষণ, মাটির আর্দ্রতা ও বৃদ্ধির ধাপ অনুযায়ী পরীক্ষা সাজাবে।',
    'photoTitle': 'ফসলের পাতার ছবি পরীক্ষা করুন',
    'photoInstructions': 'দিনের আলোতে আক্রান্ত একটি পাতার পরিষ্কার ছবি তুলুন। পাতায় ফোকাস রাখুন, ফ্রেমে পাতাটি বড় করে নিন এবং ছায়া এড়ান। ছবিটি Flask ব্যাকএন্ডে বিশ্লেষণের জন্য যাবে, খামারের ডেটাবেসে রাখা হবে না।',
    'takePhoto': 'ছবি তুলুন',
    'choosePhoto': 'গ্যালারি থেকে নিন',
    'analyzePhoto': 'ছবি বিশ্লেষণ',
    'photoAnalyzing': 'ছবি বিশ্লেষণ হচ্ছে…',
    'photoFirstRun': 'প্রথমবার বিশ্লেষণে Flask চালানো কম্পিউটারে মডেল ডাউনলোড হওয়ায় বেশি সময় লাগতে পারে।',
    'photoCaptureError': 'ক্যামেরা বা গ্যালারি খোলা যায়নি। আবার চেষ্টা করুন।',
    'photoBackendError': 'Flask-এর সঙ্গে সংযোগ হচ্ছে না। ব্যাকএন্ড চালু আছে এবং অ্যাপের API ঠিক আছে কি না দেখুন।',
    'photoAnalysisError': 'ছবি বিশ্লেষণ শেষ হয়নি। আবার চেষ্টা করুন।',
    'photoTimeout':
        'ছবি বিশ্লেষণে বেশি সময় লাগছে। ব্যাকএন্ড দেখে আবার চেষ্টা করুন।',
    'photoPreviewError': 'ছবিটি দেখানো যায়নি।',
    'photoResultsTitle': 'ছবির সম্ভাব্য মিল',
    'photoScoreNote': 'মডেলের স্কোর সম্ভাব্য ফল তুলনা করতে সাহায্য করে; এটি রোগের সম্ভাবনা নয়।',
    'photoUnsupportedCrop':
        'এই মডেলে বেছে নেওয়া ফসল নেই। এর পরামর্শ নির্ভরযোগ্য ধরে নেবেন না।',
    'photoCropMismatch': 'ছবির সবচেয়ে বেশি মিল অন্য ফসলের সঙ্গে। পাতার কাছ থেকে আবার ছবি তুলুন এবং ফসলের নাম ঠিক আছে কি না দেখুন।',
    'photoNextCheckTitle': 'এরপর যা পরীক্ষা করবেন',
    'photoDisclaimer': 'ছবি পরীক্ষা ১৪টি ফসলের ৩৮টি পাতার অবস্থা চেনে। স্থানীয় রোগ, পোকা, পুষ্টির সমস্যা, শিকড় বা পানির সমস্যা বাদ পড়তে পারে। কোনো চিকিৎসার আগে স্থানীয়ভাবে কারণ নিশ্চিত করুন।',
    'photoContextTitle': 'খেতের আরও তথ্য দিন',
    'photoContextNote': 'পাতার মডেল ছবিটি প্রাথমিকভাবে দেখে। স্থানীয় AI ফল ও খেতের তথ্য দিয়ে পরীক্ষা তৈরি করে; এই লেখা Flask কম্পিউটারেই থাকে।',
    'photoAction_healthy': 'ছবিটি সুস্থ পাতার সঙ্গে বেশি মেলে। তবু ক্ষতি দেখা গেলে আক্রান্ত অংশের কাছ থেকে ছবি তুলুন এবং নিচের লক্ষণ নির্দেশিকা ব্যবহার করুন।',
    'photoAction_viral': 'নতুন পাতা বিকৃত কি না এবং কয়েকটি গাছে পোকা আছে কি না দেখুন। গাছ তুলবেন বা স্প্রে করবেন না—আগে স্থানীয় কৃষি আধিকারিকের পরামর্শ নিন। ছবি দিয়ে ভাইরাস নিশ্চিত করা যায় না।',
    'photoAction_bacterial': 'কয়েকটি আক্রান্ত ও সুস্থ গাছ তুলনা করুন, দাগ ছড়াচ্ছে কি না লিখে রাখুন এবং গাছের মাঝে যন্ত্র পরিষ্কার করুন। স্প্রে করার আগে স্থানীয়ভাবে নিশ্চিত করুন।',
    'photoAction_pest': 'পাতার নিচে পোকা, ডিম বা জাল ভালো করে দেখুন। নিয়ন্ত্রণের সিদ্ধান্তের আগে পোকা শনাক্ত করুন।',
    'photoAction_fungal_or_leaf_spot': 'কয়েকটি গাছের পাতার দুই দিক দেখুন এবং দাগ বাড়ছে কি না লিখে রাখুন। সম্ভব হলে পাতায় জল দেবেন না; চিকিৎসার আগে স্থানীয়ভাবে রোগ নিশ্চিত করুন।',
    'cropLabel': 'ফসল',
    'crop_rice': 'ধান',
    'crop_wheat': 'গম',
    'crop_potato': 'আলু',
    'crop_tomato': 'টমেটো',
    'crop_maize': 'ভুট্টা',
    'crop_cotton': 'তুলা',
    'crop_other': 'অন্যান্য',
    'soilState': 'গোড়ার মাটির আর্দ্রতা',
    'soil_dry': 'শুকনো',
    'soil_normal': 'আর্দ্র',
    'soil_wet': 'খুব ভেজা / পানি জমে আছে',
    'symptomPrompt': 'যে লক্ষণগুলি দেখা যাচ্ছে সব বেছে নিন',
    'symptom_spots': 'পাতায় দাগ',
    'symptom_yellowing': 'পাতা হলুদ',
    'symptom_wilting': 'গাছ নেতিয়ে পড়া',
    'symptom_curling': 'পাতা কুঁকড়ানো',
    'symptom_holes': 'পাতায় ছিদ্র বা কাটা দাগ',
    'symptom_insects': 'পোকা দেখা যাচ্ছে',
    'symptom_sticky': 'আঠালো পদার্থ',
    'symptom_stunted': 'গাছের বৃদ্ধি কম',
    'symptom_whiteGrowth': 'সাদা গুঁড়োর মতো আস্তরণ',
    'analyzeSymptoms': 'পরামর্শ দেখুন',
    'generatingAdvice': 'খেতের পরীক্ষা তৈরি হচ্ছে…',
    'fieldAdviceTimeout': 'স্থানীয় AI সময়মতো উত্তর দেয়নি। আবার চেষ্টা করুন।',
    'fieldAdviceError': 'খেতের পরামর্শ তৈরি করা যায়নি। আবার চেষ্টা করুন।',
    'localAiSetup': 'Flask কম্পিউটারে Ollama চালু করে এই কমান্ড দিন: ollama pull qwen2.5:3b',
    'cropStageLabel': 'ফসলের বৃদ্ধির ধাপ (ঐচ্ছিক)',
    'cropStageHint': 'যেমন: ফুল আসা, ফল ধরা, বোনার ৩০ দিন পরে',
    'fieldAssessmentTitle': 'খেতের মূল্যায়ন',
    'fieldChecksTitle': 'এই পরিস্থিতিতে যা পরীক্ষা করবেন',
    'medicineAdviceTitle': 'ওষুধের পরামর্শ',
    'adviceSafetyNote': 'AI-এর খেত পরীক্ষা নিশ্চিত রোগ নির্ণয় নয়। সরকারি উৎসে ফসল ও রোগ মিলে গেলেই ওষুধের বিকল্প দেখানো হয়। স্থানীয়ভাবে নিশ্চিত করুন এবং পণ্যের লেবেল মানুন; শুধু ছবির স্কোর দেখে স্প্রে করবেন না।',
    'refreshAdvice': 'এই খেতের তথ্য দিয়ে আবার তৈরি করুন',
    'selectSymptom': 'আগে অন্তত একটি লক্ষণ বেছে নিন।',
    'resetSymptoms': 'আবার শুরু করুন',
    'possibleIssue': 'সম্ভাব্য সমস্যা',
    'resultFor': 'ফসল',
    'nextChecks': 'যা পরীক্ষা করবেন',
    'cause_leafDisease': 'পাতার রোগ হতে পারে',
    'cause_suckingPests': 'রস-চোষা পোকা থাকতে পারে',
    'cause_pestDamage': 'পোকার ক্ষতি হতে পারে',
    'cause_waterStress': 'শুকনো মাটির কারণে গাছ নেতিয়ে পড়তে পারে',
    'cause_waterlogging': 'অতিরিক্ত পানি বা শিকড়ের সমস্যা হতে পারে',
    'cause_yellowLeaves': 'পাতা হলুদ হওয়ার একাধিক কারণ থাকতে পারে',
    'cause_curling': 'পাতা কুঁকড়ানোর একাধিক কারণ থাকতে পারে',
    'cause_growthStress': 'বিভিন্ন চাপে গাছের বৃদ্ধি কমতে পারে',
    'cause_unclear': 'এই লক্ষণগুলি থেকে একটি নির্দিষ্ট কারণ বোঝা যাচ্ছে না',
    'step_inspect': 'কয়েকটি গাছের পাতার দুই দিক দেখুন। পোকা, জাল এবং দাগের পরিবর্তন খেয়াল করুন।',
    'step_remove':
        'শুধু খুব আক্রান্ত ঝরে পড়া পাতা সরান; সুস্থ পাতা বেশি কাটবেন না।',
    'step_water': 'উপরের মাটির নিচে আর্দ্রতা দেখুন। শুকনো হলে গোড়ায় জল দিন; মাটি জলমগ্ন রাখবেন না।',
    'step_drain':
        'পানি জমে আছে কি না দেখুন; সম্ভব হলে নিষ্কাশনের ব্যবস্থা করুন।',
    'step_monitor':
        'আক্রান্ত ছোট অংশটি চিহ্নিত করে কয়েক দিন লক্ষণ বাড়ছে কি না দেখুন।',
    'step_expert': 'কীটনাশক বা সার ব্যবহারের আগে ছবি ও নমুনা স্থানীয় কৃষি আধিকারিক বা কৃষি কেন্দ্রে দেখান।',
    'guideDisclaimer': 'এটি লক্ষণভিত্তিক সাধারণ পরামর্শ, ছবির AI রোগ নির্ণয় নয়। চিকিৎসার আগে স্থানীয়ভাবে কারণ নিশ্চিত করুন।',
  },
  'hi': {
    'cropDoctorIntro': 'खेत में जो दिख रहा है, वह दर्ज करें। स्थानीय AI फसल, लक्षण, मिट्टी की नमी और बढ़वार के चरण के अनुसार जाँच सुझाएगा।',
    'photoTitle': 'फसल की पत्ती की फोटो जाँचें',
    'photoInstructions': 'दिन की रोशनी में प्रभावित पत्ती की साफ फोटो लें। पत्ती पर फोकस करें, उसे फ्रेम में बड़ा रखें और छाया से बचें। फोटो विश्लेषण के लिए आपके Flask बैकएंड को भेजी जाएगी, खेत के डेटाबेस में सेव नहीं होगी।',
    'takePhoto': 'फोटो लें',
    'choosePhoto': 'गैलरी से चुनें',
    'analyzePhoto': 'फोटो जाँचें',
    'photoAnalyzing': 'फोटो जाँची जा रही है…',
    'photoFirstRun': 'पहली जाँच में Flask वाले कंप्यूटर पर मॉडल डाउनलोड होने के कारण अधिक समय लग सकता है।',
    'photoCaptureError': 'कैमरा या गैलरी नहीं खुली। फिर से कोशिश करें।',
    'photoBackendError': 'Flask से कनेक्शन नहीं हो रहा। बैकएंड चालू रखें और ऐप का API पता जाँचें।',
    'photoAnalysisError': 'फोटो जाँच पूरी नहीं हुई। फिर से कोशिश करें।',
    'photoTimeout': 'फोटो जाँच में बहुत समय लगा। बैकएंड जाँचकर फिर कोशिश करें।',
    'photoPreviewError': 'फोटो दिखाई नहीं जा सकी।',
    'photoResultsTitle': 'फोटो से मिले संभावित मिलान',
    'photoScoreNote':
        'मॉडल स्कोर विकल्पों की तुलना करते हैं; ये बीमारी की संभावना नहीं हैं।',
    'photoUnsupportedCrop':
        'यह मॉडल चुनी गई फसल को नहीं पहचानता। इसके सुझावों पर भरोसा न करें।',
    'photoCropMismatch': 'फोटो का सबसे मजबूत मिलान दूसरी फसल से है। पत्ती की पास से फोटो लें और चुनी फसल जाँचें।',
    'photoNextCheckTitle': 'अब यह जाँचें',
    'photoDisclaimer': 'फोटो जाँच 14 फसलों की 38 पत्ती स्थितियों तक सीमित है। स्थानीय रोग, कीट, पोषण, जड़ या पानी की समस्या छूट सकती है। कोई उपचार करने से पहले स्थानीय रूप से कारण पक्का करें।',
    'photoContextTitle': 'खेत की जानकारी जोड़ें',
    'photoContextNote': 'पत्ती मॉडल पहले फोटो जाँचता है। स्थानीय AI उसके परिणाम और खेत की जानकारी से जाँच बनाता है; यह पाठ Flask कंप्यूटर पर ही रहता है।',
    'photoAction_healthy': 'फोटो स्वस्थ पत्ती से सबसे अधिक मिलती है। फिर भी नुकसान दिखे तो प्रभावित हिस्से की पास से फोटो लें और नीचे लक्षण मार्गदर्शिका देखें।',
    'photoAction_viral': 'कई पौधों में नई पत्तियों का मुड़ना और कीड़े देखें। पौधे हटाने या छिड़काव से पहले स्थानीय कृषि अधिकारी से पूछें; फोटो से वायरस पक्का नहीं होता।',
    'photoAction_bacterial': 'कई प्रभावित और स्वस्थ पौधों की तुलना करें, धब्बे फैल रहे हैं या नहीं लिखें और पौधों के बीच औजार साफ करें। छिड़काव से पहले स्थानीय पुष्टि करें।',
    'photoAction_pest': 'पत्तियों के नीचे कीड़े, अंडे या जाले ध्यान से देखें। नियंत्रण तय करने से पहले कीट पहचानें।',
    'photoAction_fungal_or_leaf_spot': 'कई पौधों की पत्तियों के दोनों तरफ देखें और धब्बों का फैलाव लिखें। संभव हो तो पत्तियों को गीला करने से बचें; उपचार से पहले स्थानीय रूप से बीमारी की पुष्टि करें।',
    'cropLabel': 'फसल',
    'crop_rice': 'धान',
    'crop_wheat': 'गेहूँ',
    'crop_potato': 'आलू',
    'crop_tomato': 'टमाटर',
    'crop_maize': 'मक्का',
    'crop_cotton': 'कपास',
    'crop_other': 'अन्य',
    'soilState': 'जड़ों के पास मिट्टी की नमी',
    'soil_dry': 'सूखी',
    'soil_normal': 'नम',
    'soil_wet': 'बहुत गीली / पानी जमा',
    'symptomPrompt': 'दिख रहे सभी लक्षण चुनें',
    'symptom_spots': 'पत्तियों पर धब्बे',
    'symptom_yellowing': 'पीली पत्तियाँ',
    'symptom_wilting': 'मुरझाना',
    'symptom_curling': 'मुड़ी पत्तियाँ',
    'symptom_holes': 'छेद या कुतरे किनारे',
    'symptom_insects': 'कीड़े दिख रहे हैं',
    'symptom_sticky': 'चिपचिपा पदार्थ',
    'symptom_stunted': 'धीमी या रुकी बढ़त',
    'symptom_whiteGrowth': 'सफेद पाउडर जैसी परत',
    'analyzeSymptoms': 'सलाह देखें',
    'generatingAdvice': 'खेत की जाँच तैयार हो रही है…',
    'fieldAdviceTimeout': 'स्थानीय AI ने समय पर जवाब नहीं दिया। फिर कोशिश करें।',
    'fieldAdviceError': 'खेत की सलाह नहीं बन सकी। फिर कोशिश करें।',
    'localAiSetup': 'Flask कंप्यूटर पर Ollama चालू करें, फिर चलाएँ: ollama pull qwen2.5:3b',
    'cropStageLabel': 'फसल की बढ़वार का चरण (वैकल्पिक)',
    'cropStageHint': 'उदाहरण: फूल आना, फल लगना, बुवाई के 30 दिन बाद',
    'fieldAssessmentTitle': 'खेत का आकलन',
    'fieldChecksTitle': 'इस मामले में जाँचें',
    'medicineAdviceTitle': 'दवा की सलाह',
    'adviceSafetyNote': 'AI की खेत-जाँच पक्की बीमारी की पहचान नहीं है। दवा का विकल्प तभी दिखता है जब सरकारी स्रोत में फसल और बीमारी का मेल हो। स्थानीय पुष्टि करें और उत्पाद का लेबल मानें; केवल फोटो स्कोर पर छिड़काव न करें।',
    'refreshAdvice': 'इस खेत की जानकारी से जाँच बनाएँ',
    'selectSymptom': 'पहले कम से कम एक लक्षण चुनें।',
    'resetSymptoms': 'फिर से शुरू करें',
    'possibleIssue': 'संभावित समस्या',
    'resultFor': 'फसल',
    'nextChecks': 'जाँच के सुझाव',
    'cause_leafDisease': 'पत्तियों की बीमारी हो सकती है',
    'cause_suckingPests': 'रस चूसने वाले कीट हो सकते हैं',
    'cause_pestDamage': 'कीटों से नुकसान हो सकता है',
    'cause_waterStress': 'सूखी मिट्टी से पौधा मुरझा सकता है',
    'cause_waterlogging': 'ज्यादा पानी या जड़ों की समस्या हो सकती है',
    'cause_yellowLeaves': 'पत्तियाँ पीली होने के कई कारण हो सकते हैं',
    'cause_curling': 'पत्तियाँ मुड़ने के कई कारण हो सकते हैं',
    'cause_growthStress': 'कई तरह के तनाव से बढ़त धीमी हो सकती है',
    'cause_unclear': 'इन लक्षणों से एक स्पष्ट कारण पता नहीं चलता',
    'step_inspect': 'कई पौधों की पत्तियों के दोनों तरफ देखें। कीड़े, जाले और धब्बों में बदलाव नोट करें।',
    'step_remove': 'केवल बहुत प्रभावित गिरी हुई पत्तियाँ हटाएँ; स्वस्थ पत्तियाँ अधिक न तोड़ें।',
    'step_water': 'ऊपरी मिट्टी के नीचे नमी जाँचें। सूखी हो तो जड़ों में पानी दें; मिट्टी को जलभराव में न रखें।',
    'step_drain': 'पानी जमा है या नहीं देखें; संभव हो तो निकासी सुधारें।',
    'step_monitor': 'छोटे प्रभावित हिस्से को चिन्हित करें और अगले कुछ दिनों तक फैलाव देखें।',
    'step_expert': 'कीटनाशक या खाद देने से पहले साफ फोटो और नमूना स्थानीय कृषि अधिकारी या KVK को दिखाएँ।',
    'guideDisclaimer': 'यह लक्षणों पर आधारित सामान्य सलाह है, AI फोटो जाँच नहीं। उपचार से पहले स्थानीय विशेषज्ञ से कारण की पुष्टि करें।',
  },
};

const Map<String, Map<String, String>> cropDoctorGuidanceTranslations = {
  'en': {
    'photoModelTopMatch': 'Model’s strongest match (different crop)',
    'photoWeakMatchesTitle': 'Weaker possibilities for your selected crop',
    'photoConfirmTitle': 'Signs to compare in the field',
    'photoConfirm_generic': 'Check several plants and compare new and older leaves. A photo alone cannot confirm the cause.',
    'photoConfirm_tomato_bacterial_spot': 'Small dark, sometimes water-soaked spots with yellow halos can fit bacterial spot. Septoria can look similar; compare several leaves and inspect fruit spots too.',
    'photoConfirm_tomato_early_blight': 'Look for brown, round spots with target-like rings, often starting on older lower leaves.',
    'photoConfirm_tomato_late_blight': 'Look for rapidly spreading, dark water-soaked patches; white growth may appear underneath in humid conditions. If seen, seek local advice promptly.',
    'photoConfirm_tomato_leaf_mold': 'Compare both sides: yellow patches above with olive or brown velvety growth underneath, often in humid crops, fit leaf mold.',
    'photoConfirm_tomato_septoria_leaf_spot': 'Look for many small round spots with dark edges and pale gray or tan centers, often on older lower leaves. Early blight usually has larger target-like rings.',
    'photoConfirm_tomato_spider_mites': 'Look underneath for tiny moving mites, fine stippling, or webbing. Tap a leaf over white paper and check for moving specks.',
    'photoConfirm_tomato_target_spot': 'Look for brown lesions with concentric rings. Target spot and early blight can look alike; compare several leaves before deciding.',
    'photoConfirm_tomato_yellow_leaf_curl_virus': 'Small upward-curled yellow leaves and stunting can fit this virus, but symptoms alone cannot confirm it. Check young leaves for whiteflies and ask for local diagnosis.',
    'photoConfirm_tomato_mosaic_virus': 'Mottled light and dark green leaves or distortion can fit a virus, but other stresses can look similar. Lab or expert confirmation is needed.',
    'photoConfirm_tomato_healthy': 'No clear disease pattern is visible in this photo. Check the whole plant and use the symptom guide if damage remains.',
    'photoConfirm_potato_early_blight': 'Look for round brown spots with target-like rings, usually first on older lower leaves.',
    'photoConfirm_potato_late_blight': 'Look for fast-spreading, dark water-soaked patches; white growth may appear underneath in humid conditions. Seek local advice promptly if present.',
    'photoConfirm_potato_healthy': 'No clear leaf disease pattern is visible in this photo. Check stems, lower leaves, and nearby plants for other signs.',
    'photoConfirm_maize_gray_leaf_spot': 'Look for long gray-brown rectangular lesions whose edges follow and stop at the leaf veins.',
    'photoConfirm_maize_common_rust': 'Look for raised, elongated rust-brown pustules on both sides of the leaf; compare several leaves.',
    'photoConfirm_maize_northern_leaf_blight': 'Look for long cigar-shaped gray-green to tan lesions running along the leaf, often beginning on lower leaves.',
    'photoConfirm_maize_healthy': 'No clear leaf disease pattern is visible in this photo. Check several plants and the lower canopy.',
    'photoTreatmentTitle': 'Medicine options to discuss',
    'photoTreatmentCropMismatch': 'No medicine suggestion yet: the strongest visual match is a different crop. Check the crop selection or retake a close, clear leaf photo.',
    'photoTreatmentUnsupported': 'No medicine suggestion: this crop is outside the photo model’s supported crops. Ask a local KVK or agriculture officer to identify the problem.',
    'photoTreatmentNoSpecific': 'No medicine is suggested for this photo match. Confirm the cause with your local KVK or agriculture officer before applying anything.',
    'photoTreatmentHealthy': 'The photo has no clear disease match, so do not spray a pesticide based on this result.',
    'photoTreatmentCaution': 'These are ingredients to ask about, not a prescription. Confirm the disease locally. Use only a product currently labelled for this crop and disease, and follow its dose, safety gear, re-entry time, and pre-harvest interval. Do not mix products.',
    'photoMedicine_tomato_early_blight': 'If tomato early blight is confirmed, ask your KVK about copper oxychloride or carbendazim 12% + mancozeb 63% WP. (ICAR 2025 advisory.)',
    'photoMedicine_tomato_late_blight': 'If tomato late blight is confirmed, ask your KVK about a tomato-labelled fungicide containing mancozeb or cymoxanil + mancozeb. Fast-spreading blight needs prompt local advice. (PPQS tomato IPM package.)',
    'photoMedicine_tomato_septoria_leaf_spot': 'If Septoria leaf spot is confirmed on tomato, ask about a currently tomato-labelled mancozeb product. (PPQS tomato IPM package.)',
    'photoMedicine_tomato_spider_mites': 'Only if mites are confirmed under the leaves, ask about a tomato-labelled miticide containing fenazaquin or spiromesifen. (PPQS tomato IPM package.)',
    'photoMedicine_potato_early_blight': 'If potato early blight is confirmed, ask whether carbendazim 12% + mancozeb 63% WP is currently labelled for this use. (PPQS product label.)',
    'photoMedicine_potato_late_blight': 'If potato late blight is confirmed, ask about metalaxyl-M 4% + mancozeb 64% WP, which has a potato late-blight label. Follow the current product label. (PPQS.)',
    'photoMedicine_virus': 'There is no spray that cures a plant virus. Confirm the diagnosis locally; manage an insect vector only if it is identified and a local adviser recommends a labelled control.',
    'photoFieldStepTitle': 'A useful field step',
    'photoFieldStep_generic': 'Do not spray based only on this result. Record where the symptoms start, compare several plants, and take a clear photo of both leaf sides.',
    'photoFieldStep_tomato_bacterial_spot': 'Mark the affected patch and compare leaf and fruit spots on several plants. Avoid working among wet plants and clean tools; bacterial spot can resemble Septoria, so confirm locally before treatment.',
    'photoFieldStep_tomato_early_blight': 'Mark a few affected plants and check whether spots move from older lower leaves upward. Keep foliage dry where practical and avoid removing healthy leaves unnecessarily.',
    'photoFieldStep_tomato_late_blight': 'Because late blight can spread quickly, photograph the whole plant and leaf underside and contact your local KVK or agriculture officer promptly. Do not choose a spray from this photo result alone.',
    'photoFieldStep_tomato_leaf_mold': 'Check whether the underside growth aligns with yellow patches above. Improve airflow and avoid wetting leaves where practical; note if the crop is under cover or in a humid area.',
    'photoFieldStep_tomato_septoria_leaf_spot': 'Check older lower leaves and mark how far spotting has spread. Keep foliage dry where practical; compare with early blight and bacterial spot before treatment.',
    'photoFieldStep_tomato_spider_mites': 'Use a hand lens or white-paper tap check to confirm moving mites under leaves. Check several plants and beneficial insects before choosing any control.',
    'photoFieldStep_tomato_target_spot': 'Compare ringed spots on several leaves with early blight. Mark the affected area and get a local diagnosis if the patterns overlap.',
    'photoFieldStep_tomato_yellow_leaf_curl_virus': 'Check young leaves for whiteflies and tag the affected plants. Ask a local expert or lab to confirm before removing plants or applying a treatment.',
    'photoFieldStep_tomato_mosaic_virus': 'Tag affected plants, avoid moving sap on hands or tools between plants, and seek local or lab confirmation. Do not treat a suspected virus from the photo alone.',
    'photoFieldStep_tomato_healthy': 'If the plant is still stressed, check root-zone moisture, stems, and new growth. Use the symptom guide below; a healthy-leaf match does not rule out other problems.',
    'photoFieldStep_potato_early_blight': 'Check older lower leaves and mark whether ringed spots are spreading upward. Keep foliage dry where practical and compare several plants before treatment.',
    'photoFieldStep_potato_late_blight': 'If dark patches are spreading quickly, photograph the whole plant and leaf underside and contact your local KVK or agriculture officer promptly. Do not choose a spray from the photo alone.',
    'photoFieldStep_potato_healthy': 'If symptoms continue, inspect stems, roots, and soil moisture and compare nearby plants. This photo cannot rule out non-leaf problems.',
    'photoFieldStep_maize_gray_leaf_spot': 'Check whether rectangular lesions follow the veins and whether they are moving from lower to upper leaves. Mark affected rows and seek local advice if the upper canopy is becoming affected.',
    'photoFieldStep_maize_common_rust': 'Inspect both leaf surfaces on several plants and note whether new leaves are developing pustules. Record the hybrid and crop stage for your local adviser.',
    'photoFieldStep_maize_northern_leaf_blight': 'Check whether long lesions are spreading from lower to upper leaves. Record the crop stage and affected area, then compare a fresh close-up with a local adviser.',
    'photoFieldStep_maize_healthy': 'If symptoms remain, check stems, roots, soil moisture, and several plants. This photo cannot rule out non-leaf problems.',
  },
  'bn': {
    'photoModelTopMatch': 'মডেলের সবচেয়ে বেশি মিল (অন্য ফসল)',
    'photoWeakMatchesTitle': 'নির্বাচিত ফসলের দুর্বল সম্ভাব্য মিল',
    'photoConfirmTitle': 'খেতে এই লক্ষণগুলি মিলিয়ে দেখুন',
    'photoConfirm_generic': 'কয়েকটি গাছের নতুন ও পুরোনো পাতা তুলনা করুন। শুধু ছবি দেখে কারণ নিশ্চিত করা যায় না।',
    'photoConfirm_tomato_bacterial_spot': 'হলুদ বলয়সহ ছোট কালচে, কখনও জলভেজা দাগ ব্যাকটেরিয়াজনিত দাগ হতে পারে। সেপটোরিয়ার মতোও দেখায়; কয়েকটি পাতা ও ফলের দাগ মিলিয়ে দেখুন।',
    'photoConfirm_tomato_early_blight': 'পুরোনো নিচের পাতায় আগে শুরু হওয়া বাদামি গোল দাগে লক্ষ্যচিহ্নের মতো বলয় আছে কি না দেখুন।',
    'photoConfirm_tomato_late_blight': 'দ্রুত ছড়ানো কালচে জলভেজা দাগ দেখুন; আর্দ্রতায় পাতার নিচে সাদা বৃদ্ধি হতে পারে। এমন হলে দ্রুত স্থানীয় পরামর্শ নিন।',
    'photoConfirm_tomato_leaf_mold': 'পাতার দুই দিক তুলনা করুন: উপরে হলুদ দাগ ও ঠিক নিচে জলপাই-বাদামি মখমলের মতো বৃদ্ধি, বিশেষত আর্দ্র খেতে, লিফ মোল্ডের লক্ষণ হতে পারে।',
    'photoConfirm_tomato_septoria_leaf_spot': 'পুরোনো নিচের পাতায় গাঢ় কিনারা ও হালকা ধূসর বা খয়েরি কেন্দ্রসহ অনেক ছোট গোল দাগ দেখুন। আর্লি ব্লাইটের বলয় সাধারণত বড় হয়।',
    'photoConfirm_tomato_spider_mites': 'পাতার নিচে ছোট চলমান মাইট, সূক্ষ্ম ফিকে বিন্দু বা জাল দেখুন। সাদা কাগজের ওপর পাতা টোকা দিয়ে চলমান বিন্দু খুঁজুন।',
    'photoConfirm_tomato_target_spot': 'বাদামি দাগে একাধিক বলয় দেখুন। টার্গেট স্পট ও আর্লি ব্লাইট দেখতে মেলে; সিদ্ধান্তের আগে কয়েকটি পাতা তুলনা করুন।',
    'photoConfirm_tomato_yellow_leaf_curl_virus': 'ছোট হলুদ, ওপরদিকে কুঁকড়ানো পাতা ও বৃদ্ধি কমা এই ভাইরাসের মতো হতে পারে, তবে শুধু লক্ষণ দেখে নিশ্চিত নয়। নতুন পাতায় সাদা মাছি দেখুন ও স্থানীয়ভাবে যাচাই করুন।',
    'photoConfirm_tomato_mosaic_virus': 'পাতায় হালকা-গাঢ় সবুজ ছোপ বা বিকৃতি ভাইরাসের মতো হতে পারে; অন্য চাপেও এমন হয়। বিশেষজ্ঞ বা ল্যাবে নিশ্চিত করুন।',
    'photoConfirm_tomato_healthy': 'এই ছবিতে রোগের স্পষ্ট নকশা দেখা যাচ্ছে না। পুরো গাছ দেখুন; ক্ষতি থাকলে নিচের লক্ষণ নির্দেশিকা ব্যবহার করুন।',
    'photoConfirm_potato_early_blight': 'পুরোনো নিচের পাতায় আগে হওয়া বাদামি গোল দাগে লক্ষ্যচিহ্নের মতো বলয় আছে কি না দেখুন।',
    'photoConfirm_potato_late_blight': 'দ্রুত ছড়ানো কালচে জলভেজা দাগ দেখুন; আর্দ্রতায় পাতার নিচে সাদা বৃদ্ধি হতে পারে। থাকলে দ্রুত স্থানীয় পরামর্শ নিন।',
    'photoConfirm_potato_healthy': 'এই ছবিতে পাতার রোগের স্পষ্ট লক্ষণ নেই। কাণ্ড, নিচের পাতা ও পাশের গাছও দেখুন।',
    'photoConfirm_maize_gray_leaf_spot':
        'পাতার শিরা বরাবর থেমে যাওয়া লম্বাটে ধূসর-বাদামি আয়তাকার দাগ খুঁজুন।',
    'photoConfirm_maize_common_rust': 'পাতার দুই পাশে উঁচু লম্বাটে মরচে-বাদামি ফুসকুড়ি দেখুন; কয়েকটি পাতা মিলিয়ে নিন।',
    'photoConfirm_maize_northern_leaf_blight': 'নিচের পাতায় আগে শুরু হওয়া শিরা বরাবর লম্বা নৌকার মতো ধূসর-সবুজ থেকে খয়েরি দাগ দেখুন।',
    'photoConfirm_maize_healthy': 'এই ছবিতে পাতার রোগের স্পষ্ট নকশা নেই। কয়েকটি গাছ ও নিচের পাতা পরীক্ষা করুন।',
    'photoTreatmentTitle': 'যে ওষুধের বিষয়ে পরামর্শ নেবেন',
    'photoTreatmentCropMismatch': 'এখনই ওষুধের পরামর্শ নয়: ছবির সবচেয়ে বেশি মিল অন্য ফসলের সঙ্গে। ফসলের নাম ঠিক আছে কি না দেখুন, অথবা পাতার পরিষ্কার কাছের ছবি তুলুন।',
    'photoTreatmentUnsupported': 'ওষুধের পরামর্শ নয়: এই ফসলটি ছবির মডেলের আওতায় নেই। সমস্যাটি শনাক্ত করতে স্থানীয় KVK বা কৃষি আধিকারিকের পরামর্শ নিন।',
    'photoTreatmentNoSpecific': 'এই ছবির মিল দেখে ওষুধ বলা হচ্ছে না। কিছু প্রয়োগের আগে স্থানীয় KVK বা কৃষি আধিকারিকের কাছে কারণ নিশ্চিত করুন।',
    'photoTreatmentHealthy': 'ছবিতে রোগের স্পষ্ট মিল নেই, তাই এই ফলের ভিত্তিতে কীটনাশক স্প্রে করবেন না।',
    'photoTreatmentCaution': 'এগুলি পরামর্শের জন্য সক্রিয় উপাদান, প্রেসক্রিপশন নয়। স্থানীয়ভাবে রোগ নিশ্চিত করুন। এই ফসল ও রোগের জন্য বর্তমান লেবেলযুক্ত পণ্যই ব্যবহার করুন এবং লেবেলের মাত্রা, সুরক্ষা, পুনঃপ্রবেশ ও ফসল তোলার আগের অপেক্ষার সময় মানুন। ওষুধ মেশাবেন না।',
    'photoMedicine_tomato_early_blight': 'টমেটোর আর্লি ব্লাইট নিশ্চিত হলে KVK-তে কপার অক্সিক্লোরাইড অথবা কারবেন্ডাজিম ১২% + ম্যানকোজেব ৬৩% WP সম্পর্কে জিজ্ঞেস করুন। (ICAR ২০২৫ পরামর্শ।)',
    'photoMedicine_tomato_late_blight': 'টমেটোর লেট ব্লাইট নিশ্চিত হলে, টমেটোর জন্য লেবেলযুক্ত ম্যানকোজেব অথবা সাইমোক্সানিল + ম্যানকোজেব ছত্রাকনাশক সম্পর্কে KVK-তে জিজ্ঞেস করুন। দ্রুত ছড়ালে দ্রুত স্থানীয় পরামর্শ নিন। (PPQS টমেটো IPM প্যাকেজ।)',
    'photoMedicine_tomato_septoria_leaf_spot': 'টমেটোতে সেপটোরিয়া নিশ্চিত হলে, টমেটোর জন্য বর্তমান লেবেলযুক্ত ম্যানকোজেব পণ্য সম্পর্কে জিজ্ঞেস করুন। (PPQS টমেটো IPM প্যাকেজ।)',
    'photoMedicine_tomato_spider_mites': 'পাতার নিচে মাইট নিশ্চিত হলেই, টমেটোর জন্য লেবেলযুক্ত ফেনাজাকুইন বা স্পাইরোমেসিফেন মাইটনাশক সম্পর্কে জিজ্ঞেস করুন। (PPQS টমেটো IPM প্যাকেজ।)',
    'photoMedicine_potato_early_blight': 'আলুর আর্লি ব্লাইট নিশ্চিত হলে, কারবেন্ডাজিম ১২% + ম্যানকোজেব ৬৩% WP এই ব্যবহারের জন্য এখন লেবেলযুক্ত কি না জিজ্ঞেস করুন। (PPQS পণ্য লেবেল।)',
    'photoMedicine_potato_late_blight': 'আলুর লেট ব্লাইট নিশ্চিত হলে, আলুর এই রোগের জন্য লেবেলযুক্ত মেটাল্যাক্সিল-M ৪% + ম্যানকোজেব ৬৪% WP সম্পর্কে জিজ্ঞেস করুন। বর্তমান পণ্যের লেবেল মানুন। (PPQS।)',
    'photoMedicine_virus': 'গাছের ভাইরাস সারানোর স্প্রে নেই। স্থানীয়ভাবে রোগ নিশ্চিত করুন; পোকা বাহক শনাক্ত হলে তবেই স্থানীয় পরামর্শে লেবেলযুক্ত নিয়ন্ত্রণ নিন।',
    'photoFieldStepTitle': 'খেতে করণীয়',
    'photoFieldStep_generic': 'শুধু এই ফল দেখে স্প্রে করবেন না। লক্ষণ কোথা থেকে শুরু হয়েছে লিখুন, কয়েকটি গাছ তুলনা করুন এবং পাতার দুই দিকের পরিষ্কার ছবি তুলুন।',
    'photoFieldStep_tomato_bacterial_spot': 'আক্রান্ত অংশ চিহ্নিত করে কয়েকটি গাছের পাতা ও ফলের দাগ তুলনা করুন। ভেজা গাছে কাজ এড়ান ও যন্ত্র পরিষ্কার করুন; সেপটোরিয়ার মতো দেখাতে পারে, তাই চিকিৎসার আগে স্থানীয়ভাবে নিশ্চিত করুন।',
    'photoFieldStep_tomato_early_blight': 'কয়েকটি আক্রান্ত গাছ চিহ্নিত করুন; পুরোনো নিচের পাতা থেকে দাগ ওপরের দিকে ছড়াচ্ছে কি না দেখুন। সম্ভব হলে পাতা শুকনো রাখুন এবং অকারণে সুস্থ পাতা তুলবেন না।',
    'photoFieldStep_tomato_late_blight': 'লেট ব্লাইট দ্রুত ছড়াতে পারে। পুরো গাছ ও পাতার নিচের দিকের ছবি নিয়ে দ্রুত স্থানীয় কৃষি কেন্দ্র বা আধিকারিকের সঙ্গে কথা বলুন। শুধু ছবির ফল দেখে স্প্রে বাছবেন না।',
    'photoFieldStep_tomato_leaf_mold': 'পাতার নিচের বৃদ্ধি উপরের হলুদ দাগের সঙ্গে মেলে কি না দেখুন। সম্ভব হলে বাতাস চলাচল বাড়ান, পাতা ভেজানো এড়ান এবং আর্দ্রতা লিখে রাখুন।',
    'photoFieldStep_tomato_septoria_leaf_spot': 'পুরোনো নিচের পাতা পরীক্ষা করে দাগ কতদূর ছড়িয়েছে চিহ্নিত করুন। সম্ভব হলে পাতা শুকনো রাখুন; চিকিৎসার আগে আর্লি ব্লাইট ও ব্যাকটেরিয়ার দাগের সঙ্গে তুলনা করুন।',
    'photoFieldStep_tomato_spider_mites': 'হ্যান্ড লেন্স বা সাদা কাগজে পাতা টোকা দিয়ে পাতার নিচে চলমান মাইট আছে কি না নিশ্চিত করুন। নিয়ন্ত্রণ বাছার আগে কয়েকটি গাছ ও উপকারী পোকা দেখুন।',
    'photoFieldStep_tomato_target_spot': 'কয়েকটি পাতার বলয়যুক্ত দাগ আর্লি ব্লাইটের সঙ্গে তুলনা করুন। আক্রান্ত অংশ চিহ্নিত করুন; লক্ষণ মিলে গেলে স্থানীয়ভাবে রোগ নিশ্চিত করুন।',
    'photoFieldStep_tomato_yellow_leaf_curl_virus': 'নতুন পাতায় সাদা মাছি দেখুন এবং আক্রান্ত গাছ চিহ্নিত করুন। গাছ তোলা বা চিকিৎসার আগে স্থানীয় বিশেষজ্ঞ বা ল্যাবে নিশ্চিত করুন।',
    'photoFieldStep_tomato_mosaic_virus': 'আক্রান্ত গাছ চিহ্নিত করুন; হাত বা যন্ত্রে গাছের রস অন্য গাছে না লাগতে দিন এবং স্থানীয় বা ল্যাব পরীক্ষা করান। শুধু ছবির ভিত্তিতে ভাইরাসের চিকিৎসা করবেন না।',
    'photoFieldStep_tomato_healthy': 'গাছ দুর্বল থাকলে গোড়ার আর্দ্রতা, কাণ্ড ও নতুন বৃদ্ধি দেখুন। নিচের লক্ষণ নির্দেশিকা ব্যবহার করুন; সুস্থ পাতার মিল অন্য সমস্যা বাদ দেয় না।',
    'photoFieldStep_potato_early_blight': 'পুরোনো নিচের পাতা পরীক্ষা করুন এবং বলয়যুক্ত দাগ ওপরের দিকে বাড়ছে কি না চিহ্নিত করুন। সম্ভব হলে পাতা শুকনো রাখুন; চিকিৎসার আগে কয়েকটি গাছ মিলিয়ে দেখুন।',
    'photoFieldStep_potato_late_blight': 'কালচে দাগ দ্রুত বাড়লে পুরো গাছ ও পাতার নিচের ছবি নিয়ে দ্রুত স্থানীয় কৃষি কেন্দ্র বা আধিকারিকের সঙ্গে যোগাযোগ করুন। শুধু ছবির ফল দেখে স্প্রে বাছবেন না।',
    'photoFieldStep_potato_healthy': 'লক্ষণ থাকলে কাণ্ড, শিকড় ও মাটির আর্দ্রতা দেখুন এবং পাশের গাছ তুলনা করুন। ছবি দিয়ে পাতার বাইরের সমস্যা বাদ দেওয়া যায় না।',
    'photoFieldStep_maize_gray_leaf_spot': 'আয়তাকার দাগ শিরা ধরে আছে কি না এবং নিচের পাতা থেকে ওপরের দিকে যাচ্ছে কি না দেখুন। আক্রান্ত সারি চিহ্নিত করুন; ওপরের পাতায় ছড়ালে স্থানীয় পরামর্শ নিন।',
    'photoFieldStep_maize_common_rust': 'কয়েকটি গাছের পাতার দুই পাশ দেখুন এবং নতুন পাতায় ফুসকুড়ি হচ্ছে কি না লিখুন। স্থানীয় পরামর্শের জন্য হাইব্রিড ও ফসলের পর্যায় লিখে রাখুন।',
    'photoFieldStep_maize_northern_leaf_blight': 'লম্বা দাগ নিচের পাতা থেকে ওপরের দিকে ছড়াচ্ছে কি না দেখুন। ফসলের পর্যায় ও আক্রান্ত অংশ লিখুন এবং নতুন কাছের ছবি স্থানীয় বিশেষজ্ঞকে দেখান।',
    'photoFieldStep_maize_healthy': 'লক্ষণ থাকলে কাণ্ড, শিকড়, মাটির আর্দ্রতা ও কয়েকটি গাছ পরীক্ষা করুন। ছবি দিয়ে পাতার বাইরের সমস্যা বাদ দেওয়া যায় না।',
  },
  'hi': {
    'photoModelTopMatch': 'मॉडल का सबसे मजबूत मिलान (दूसरी फसल)',
    'photoWeakMatchesTitle': 'चुनी हुई फसल के कमजोर संभावित मिलान',
    'photoConfirmTitle': 'खेत में इन संकेतों की तुलना करें',
    'photoConfirm_generic': 'कई पौधों की नई और पुरानी पत्तियों की तुलना करें। केवल फोटो से कारण पक्का नहीं होता।',
    'photoConfirm_tomato_bacterial_spot': 'पीले घेरे वाले छोटे गहरे, कभी पानी जैसे धब्बे बैक्टीरियल स्पॉट हो सकते हैं। सेप्टोरिया भी ऐसा दिख सकता है; कई पत्तियाँ और फल के धब्बे देखें।',
    'photoConfirm_tomato_early_blight': 'पुरानी निचली पत्तियों से शुरू हुए भूरे गोल धब्बों में लक्ष्य जैसे छल्ले देखें।',
    'photoConfirm_tomato_late_blight': 'तेजी से फैलते गहरे, पानी जैसे धब्बे देखें; नमी में पत्ती के नीचे सफेद वृद्धि हो सकती है। ऐसा दिखे तो तुरंत स्थानीय सलाह लें।',
    'photoConfirm_tomato_leaf_mold': 'पत्ती के दोनों तरफ देखें: ऊपर पीले धब्बे और ठीक नीचे जैतूनी या भूरे मखमली कण, खासकर नम खेत में, लीफ मोल्ड का संकेत हो सकते हैं।',
    'photoConfirm_tomato_septoria_leaf_spot': 'पुरानी निचली पत्तियों पर गहरे किनारे और हल्के धूसर या भूरे केंद्र वाले कई छोटे गोल धब्बे देखें। अर्ली ब्लाइट में छल्ले आमतौर पर बड़े होते हैं।',
    'photoConfirm_tomato_spider_mites': 'पत्ती के नीचे छोटे चलते माइट, बारीक पीले बिंदु या जाले देखें। पत्ती को सफेद कागज पर थपथपाकर चलते बिंदु जाँचें।',
    'photoConfirm_tomato_target_spot': 'भूरे धब्बों में कई छल्ले देखें। टारगेट स्पॉट और अर्ली ब्लाइट मिलते-जुलते हैं; फैसला करने से पहले कई पत्तियाँ देखें।',
    'photoConfirm_tomato_yellow_leaf_curl_virus': 'छोटी पीली ऊपर मुड़ी पत्तियाँ और कम बढ़त इस वायरस जैसे हो सकते हैं, पर केवल लक्षण से पुष्टि नहीं होती। नई पत्तियों पर सफेद मक्खी देखें और स्थानीय जाँच कराएँ।',
    'photoConfirm_tomato_mosaic_virus': 'हल्के-गहरे हरे चितकबरे या विकृत पत्ते वायरस जैसे हो सकते हैं; दूसरे तनाव भी ऐसे दिखते हैं। विशेषज्ञ या लैब से पुष्टि कराएँ।',
    'photoConfirm_tomato_healthy': 'इस फोटो में बीमारी का साफ पैटर्न नहीं दिखता। पूरा पौधा देखें; नुकसान हो तो नीचे लक्षण मार्गदर्शिका देखें।',
    'photoConfirm_potato_early_blight':
        'पुरानी निचली पत्तियों पर भूरे गोल धब्बों में लक्ष्य जैसे छल्ले देखें।',
    'photoConfirm_potato_late_blight': 'तेजी से फैलते गहरे, पानी जैसे धब्बे देखें; नमी में पत्ती के नीचे सफेद वृद्धि हो सकती है। दिखे तो तुरंत स्थानीय सलाह लें।',
    'photoConfirm_potato_healthy': 'इस फोटो में पत्ती की बीमारी का साफ संकेत नहीं है। तना, निचली पत्तियाँ और आसपास के पौधे भी देखें।',
    'photoConfirm_maize_gray_leaf_spot':
        'पत्ती की नसों के बीच सीमित लंबे धूसर-भूरे आयताकार धब्बे देखें।',
    'photoConfirm_maize_common_rust': 'पत्ती के दोनों तरफ उठे हुए लंबे जंग-भूरे फफोले देखें; कई पत्तियों की तुलना करें।',
    'photoConfirm_maize_northern_leaf_blight': 'निचली पत्तियों से शुरू होकर नसों के साथ जाने वाले लंबे नाव जैसे धूसर-हरे से भूरे धब्बे देखें।',
    'photoConfirm_maize_healthy': 'इस फोटो में पत्ती की बीमारी का साफ पैटर्न नहीं दिखता। कई पौधों और निचली पत्तियों की जाँच करें।',
    'photoTreatmentTitle': 'जिन दवाओं के बारे में सलाह लें',
    'photoTreatmentCropMismatch': 'अभी दवा का सुझाव नहीं: फोटो का सबसे मजबूत मिलान दूसरी फसल से है। फसल का चयन जाँचें या पत्ती की साफ, नज़दीकी फोटो लें।',
    'photoTreatmentUnsupported': 'दवा का सुझाव नहीं: यह फसल फोटो मॉडल में शामिल नहीं है। समस्या पहचानने के लिए स्थानीय KVK या कृषि अधिकारी से पूछें।',
    'photoTreatmentNoSpecific': 'इस फोटो मिलान के लिए दवा नहीं बताई जा रही है। कुछ लगाने से पहले स्थानीय KVK या कृषि अधिकारी से कारण की पुष्टि करें।',
    'photoTreatmentHealthy': 'फोटो में बीमारी का स्पष्ट मिलान नहीं है, इसलिए इस नतीजे के आधार पर कीटनाशक न छिड़कें।',
    'photoTreatmentCaution': 'ये पूछने योग्य सक्रिय घटक हैं, नुस्खा नहीं। बीमारी की स्थानीय पुष्टि करें। केवल इस फसल और बीमारी के लिए मौजूदा लेबल वाला उत्पाद इस्तेमाल करें और लेबल की मात्रा, सुरक्षा उपकरण, दोबारा खेत में जाने का समय तथा कटाई-पूर्व प्रतीक्षा अवधि मानें। उत्पाद न मिलाएँ।',
    'photoMedicine_tomato_early_blight': 'टमाटर का अर्ली ब्लाइट पक्का हो तो KVK से कॉपर ऑक्सीक्लोराइड या कार्बेन्डाजिम 12% + मैनकोजेब 63% WP के बारे में पूछें। (ICAR 2025 सलाह।)',
    'photoMedicine_tomato_late_blight': 'टमाटर का लेट ब्लाइट पक्का हो तो टमाटर के लिए लेबल वाले मैनकोजेब या साइमोक्सानिल + मैनकोजेब फफूंदनाशक के बारे में KVK से पूछें। तेजी से फैलने पर तुरंत स्थानीय सलाह लें। (PPQS टमाटर IPM पैकेज।)',
    'photoMedicine_tomato_septoria_leaf_spot': 'टमाटर में सेप्टोरिया पक्का हो तो टमाटर के लिए मौजूदा लेबल वाले मैनकोजेब उत्पाद के बारे में पूछें। (PPQS टमाटर IPM पैकेज।)',
    'photoMedicine_tomato_spider_mites': 'पत्ती के नीचे माइट पक्के दिखें तभी टमाटर के लिए लेबल वाले फेनाज़ाक्विन या स्पाइरोमेसिफेन माइटनाशक के बारे में पूछें। (PPQS टमाटर IPM पैकेज।)',
    'photoMedicine_potato_early_blight': 'आलू का अर्ली ब्लाइट पक्का हो तो पूछें कि कार्बेन्डाजिम 12% + मैनकोजेब 63% WP इस उपयोग के लिए अभी लेबल पर है या नहीं। (PPQS उत्पाद लेबल।)',
    'photoMedicine_potato_late_blight': 'आलू का लेट ब्लाइट पक्का हो तो आलू के इस रोग के लिए लेबल वाले मेटालैक्सिल-M 4% + मैनकोजेब 64% WP के बारे में पूछें। मौजूदा उत्पाद लेबल मानें। (PPQS।)',
    'photoMedicine_virus': 'पौधों के वायरस को ठीक करने वाला कोई स्प्रे नहीं है। स्थानीय पुष्टि लें; कीट वाहक पहचान में आने पर ही स्थानीय सलाह से लेबल वाला नियंत्रण अपनाएँ।',
    'photoFieldStepTitle': 'खेत में अगला कदम',
    'photoFieldStep_generic': 'केवल इस परिणाम के आधार पर छिड़काव न करें। लक्षण कहाँ से शुरू हुए लिखें, कई पौधों की तुलना करें और पत्ती के दोनों तरफ की साफ फोटो लें।',
    'photoFieldStep_tomato_bacterial_spot': 'प्रभावित हिस्से को चिन्हित करें और कई पौधों की पत्तियों व फलों के धब्बे देखें। गीले पौधों में काम न करें और औजार साफ करें; यह सेप्टोरिया जैसा दिख सकता है, इसलिए उपचार से पहले स्थानीय पुष्टि करें।',
    'photoFieldStep_tomato_early_blight': 'कुछ प्रभावित पौधों को चिन्हित करें और देखें कि पुराने निचले पत्तों से धब्बे ऊपर फैल रहे हैं या नहीं। संभव हो तो पत्तियाँ सूखी रखें और स्वस्थ पत्तियाँ अनावश्यक न हटाएँ।',
    'photoFieldStep_tomato_late_blight': 'लेट ब्लाइट तेजी से फैल सकता है। पूरे पौधे और पत्ती के नीचे की फोटो लेकर तुरंत स्थानीय कृषि केंद्र या अधिकारी से संपर्क करें। केवल फोटो के आधार पर छिड़काव न चुनें।',
    'photoFieldStep_tomato_leaf_mold': 'देखें कि पत्ती के नीचे की वृद्धि ऊपर के पीले धब्बों के ठीक सामने है या नहीं। जहाँ संभव हो हवा का आना-जाना बढ़ाएँ, पत्तियाँ गीली करने से बचें और नमी नोट करें।',
    'photoFieldStep_tomato_septoria_leaf_spot': 'पुरानी निचली पत्तियाँ जाँचें और धब्बे कहाँ तक फैले हैं चिन्हित करें। संभव हो तो पत्तियाँ सूखी रखें; उपचार से पहले अर्ली ब्लाइट और बैक्टीरियल स्पॉट से तुलना करें।',
    'photoFieldStep_tomato_spider_mites': 'हैंड लेंस या सफेद कागज पर पत्ती थपथपाकर नीचे चलते माइट की पुष्टि करें। नियंत्रण चुनने से पहले कई पौधों और लाभकारी कीटों को देखें।',
    'photoFieldStep_tomato_target_spot': 'कई पत्तियों के छल्लेदार धब्बों की अर्ली ब्लाइट से तुलना करें। प्रभावित हिस्सा चिन्हित करें; लक्षण मिलते-जुलते हों तो स्थानीय पुष्टि लें।',
    'photoFieldStep_tomato_yellow_leaf_curl_virus': 'नई पत्तियों पर सफेद मक्खी देखें और प्रभावित पौधों को चिन्हित करें। पौधे हटाने या उपचार से पहले स्थानीय विशेषज्ञ या लैब से पुष्टि कराएँ।',
    'photoFieldStep_tomato_mosaic_virus': 'प्रभावित पौधों को चिन्हित करें; हाथ या औजार से एक पौधे का रस दूसरे तक न ले जाएँ और स्थानीय या लैब जाँच कराएँ। केवल फोटो के आधार पर वायरस का उपचार न करें।',
    'photoFieldStep_tomato_healthy': 'पौधा कमजोर हो तो जड़ों के पास नमी, तना और नई बढ़त देखें। नीचे लक्षण मार्गदर्शिका देखें; स्वस्थ पत्ती का मिलान दूसरी समस्याओं को नहीं नकारता।',
    'photoFieldStep_potato_early_blight': 'पुरानी निचली पत्तियाँ जाँचें और देखें कि छल्लेदार धब्बे ऊपर फैल रहे हैं या नहीं। संभव हो तो पत्तियाँ सूखी रखें; उपचार से पहले कई पौधों की तुलना करें।',
    'photoFieldStep_potato_late_blight': 'गहरे धब्बे तेजी से बढ़ें तो पूरे पौधे और पत्ती के नीचे की फोटो लेकर तुरंत स्थानीय कृषि केंद्र या अधिकारी से संपर्क करें। केवल फोटो के आधार पर छिड़काव न चुनें।',
    'photoFieldStep_potato_healthy': 'लक्षण बने रहें तो तना, जड़ और मिट्टी की नमी जाँचें और पास के पौधों से तुलना करें। फोटो पत्ती से बाहर की समस्या को नहीं नकार सकती।',
    'photoFieldStep_maize_gray_leaf_spot': 'देखें कि आयताकार धब्बे नसों के साथ हैं और निचली से ऊपरी पत्तियों तक फैल रहे हैं या नहीं। प्रभावित कतारें चिन्हित करें; ऊपर की पत्तियाँ प्रभावित हों तो स्थानीय सलाह लें।',
    'photoFieldStep_maize_common_rust': 'कई पौधों की पत्तियों के दोनों तरफ देखें और नई पत्तियों पर फफोले बन रहे हैं या नहीं लिखें। स्थानीय सलाह के लिए हाइब्रिड और फसल का चरण नोट करें।',
    'photoFieldStep_maize_northern_leaf_blight': 'देखें कि लंबे धब्बे निचली से ऊपरी पत्तियों तक फैल रहे हैं या नहीं। फसल का चरण और प्रभावित हिस्सा लिखें और नई पास की फोटो स्थानीय विशेषज्ञ को दिखाएँ।',
    'photoFieldStep_maize_healthy': 'लक्षण बने रहें तो तना, जड़, मिट्टी की नमी और कई पौधों की जाँच करें। फोटो पत्ती से बाहर की समस्या को नहीं नकार सकती।',
  },
};
