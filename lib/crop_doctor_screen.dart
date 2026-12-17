import 'package:flutter/material.dart';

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
              if (value != null) setState(() => _crop = value);
            },
          ),
          const SizedBox(height: 16),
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
