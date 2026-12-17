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
