# krishiai

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Crop Doctor photo screening

The Crop Doctor can take a leaf photo or select one from the gallery, then send
it to the Flask backend at `http://10.0.2.2:5000/api/crop/diagnose` (the Android
emulator address for the development computer). The backend runs an ONNX model
locally. It does not save the submitted photo. On its first diagnosis request,
the backend downloads the 88.7 MB model into the current user's cache folder at
`~/.cache/krishiai`.

Install the backend packages and start Flask from the project folder:

```powershell
Set-Location C:\projects\krishiai\backend
.\venv\Scripts\python.exe -m pip install -r requirements.txt
.\venv\Scripts\python.exe app.py
```

The photo model screens for 38 leaf conditions across 14 crops. Its candidates
are not a confirmed diagnosis or calibrated disease probabilities. It has not
been validated on KrishiAI users' local field photos, and it does not identify
root, water, or nutrient problems from a leaf photo. Confirm the cause with a
local agriculture expert before treatment. Model: [plant-disease-vit by
amritrajbhagat31](https://huggingface.co/amritrajbhagat31/plant-disease-vit)
(MIT license).

## Local field checks and medicine references

Crop Doctor uses a local Ollama language model to generate field checks from
the selected crop, image-model match, reported symptoms, soil moisture, and
optional crop stage. The leaf image is not sent to Ollama; only those text
details are used. Install [Ollama for Windows](https://ollama.com/download/windows),
open a PowerShell window, and download the model once:

```powershell
ollama pull qwen2.5:3b
```

Keep Ollama running on the same computer as Flask. Flask calls its local API at
`http://127.0.0.1:11434`. To use another Ollama model, set
`KRISHIAI_OLLAMA_MODEL` before starting Flask. To use another local Ollama
address, set `KRISHIAI_OLLAMA_URL` to its `/api/chat` endpoint.

Medicine candidates are shown only for crop and condition combinations present
in the app's PPQS source list. The app does not generate pesticide products or
doses. Verify the exact local product label and ask a KVK/agriculture officer
before spraying. Official sources currently included:

- [PPQS tomato fungicide product label](https://ppqs.gov.in/sites/default/files/azoxystrobin_11.5_mancozeb_30_wp93fcrystal_crop_protection_ltd_1-merged.pdf)
- [PPQS potato fungicide product label](https://ppqs.gov.in/sites/default/files/carbendazim_12_mancozeb_63_wp93fupl_limited_1.pdf)
- [PPQS AESA based IPM package for tomato](https://ppqs.gov.in/sites/default/files/tomato.pdf)
