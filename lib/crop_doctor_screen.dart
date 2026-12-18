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
  },
};

