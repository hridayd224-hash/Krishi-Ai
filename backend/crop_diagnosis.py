"""Local ONNX based first-pass crop leaf screening.

The model is fetched on the first diagnosis request and cached outside the
repository so its 88.7 MB weights are never committed with the app.
"""

from __future__ import annotations

import json
import os
import tempfile
import threading
import urllib.request
from pathlib import Path

import numpy as np
from PIL import Image, ImageOps


MODEL_URL = (
    "https://huggingface.co/amritrajbhagat31/plant-disease-vit/resolve/"
    "78f9620/model_int8.onnx"
)
MODEL_DIR = Path.home() / ".cache" / "krishiai"
MODEL_PATH = MODEL_DIR / "plant-disease-vit-int8.onnx"
MAX_MODEL_BYTES = 120 * 1024 * 1024

# The exported classifier follows the alphabetically sorted PlantVillage class
# folders used by the training pipeline. It covers 38 leaf classes, not every
# crop, cause, or field condition.
CLASS_NAMES = [
    "Apple___Apple_scab",
    "Apple___Black_rot",
    "Apple___Cedar_apple_rust",
    "Apple___healthy",
    "Blueberry___healthy",
    "Cherry_(including_sour)___healthy",
    "Cherry_(including_sour)___Powdery_mildew",
    "Corn_(maize)___Cercospora_leaf_spot Gray_leaf_spot",
    "Corn_(maize)___Common_rust_",
    "Corn_(maize)___Northern_Leaf_Blight",
    "Corn_(maize)___healthy",
    "Grape___Black_rot",
    "Grape___Esca_(Black_Measles)",
    "Grape___Leaf_blight_(Isariopsis_Leaf_Spot)",
    "Grape___healthy",
    "Orange___Haunglongbing_(Citrus_greening)",
    "Peach___Bacterial_spot",
    "Peach___healthy",
    "Pepper,_bell___Bacterial_spot",
    "Pepper,_bell___healthy",
    "Potato___Early_blight",
    "Potato___Late_blight",
    "Potato___healthy",
    "Raspberry___healthy",
    "Soybean___healthy",
    "Squash___Powdery_mildew",
    "Strawberry___Leaf_scorch",
    "Strawberry___healthy",
    "Tomato___Bacterial_spot",
    "Tomato___Early_blight",
    "Tomato___Late_blight",
    "Tomato___Leaf_Mold",
    "Tomato___Septoria_leaf_spot",
    "Tomato___Spider_mites Two-spotted_spider_mite",
    "Tomato___Target_Spot",
    "Tomato___Tomato_Yellow_Leaf_Curl_Virus",
    "Tomato___Tomato_mosaic_virus",
    "Tomato___healthy",
]

CROP_NAMES = {
    "Apple": "Apple",
    "Blueberry": "Blueberry",
    "Cherry_(including_sour)": "Cherry",
    "Corn_(maize)": "Maize",
    "Grape": "Grape",
    "Orange": "Orange",
    "Peach": "Peach",
    "Pepper,_bell": "Bell pepper",
    "Potato": "Potato",
    "Raspberry": "Raspberry",
    "Soybean": "Soybean",
    "Squash": "Squash",
    "Strawberry": "Strawberry",
    "Tomato": "Tomato",
}

GUIDANCE_KEYS = {
    "Tomato___Bacterial_spot": "tomato_bacterial_spot",
    "Tomato___Early_blight": "tomato_early_blight",
    "Tomato___Late_blight": "tomato_late_blight",
    "Tomato___Leaf_Mold": "tomato_leaf_mold",
    "Tomato___Septoria_leaf_spot": "tomato_septoria_leaf_spot",
    "Tomato___Spider_mites Two-spotted_spider_mite": "tomato_spider_mites",
    "Tomato___Target_Spot": "tomato_target_spot",
    "Tomato___Tomato_Yellow_Leaf_Curl_Virus": "tomato_yellow_leaf_curl_virus",
    "Tomato___Tomato_mosaic_virus": "tomato_mosaic_virus",
    "Tomato___healthy": "tomato_healthy",
    "Potato___Early_blight": "potato_early_blight",
    "Potato___Late_blight": "potato_late_blight",
    "Potato___healthy": "potato_healthy",
    "Corn_(maize)___Cercospora_leaf_spot Gray_leaf_spot": "maize_gray_leaf_spot",
    "Corn_(maize)___Common_rust_": "maize_common_rust",
    "Corn_(maize)___Northern_Leaf_Blight": "maize_northern_leaf_blight",
    "Corn_(maize)___healthy": "maize_healthy",
}

_model_lock = threading.Lock()
_session = None


def _download_model() -> Path:
    if MODEL_PATH.exists() and MODEL_PATH.stat().st_size > 0:
        return MODEL_PATH

    MODEL_DIR.mkdir(parents=True, exist_ok=True)
    temporary_path = None
    try:
        with urllib.request.urlopen(
            urllib.request.Request(
                MODEL_URL, headers={"User-Agent": "KrishiAI-CropDoctor/1.0"}
            ),
            timeout=60,
        ) as response:
            content_length = int(response.headers.get("Content-Length", "0"))
            if content_length and content_length > MAX_MODEL_BYTES:
                raise ValueError("The crop model download is larger than expected.")

            with tempfile.NamedTemporaryFile(
                dir=MODEL_DIR, prefix="model-", suffix=".download", delete=False
            ) as temporary:
                temporary_path = Path(temporary.name)
                total = 0
                while True:
                    chunk = response.read(1024 * 1024)
                    if not chunk:
                        break
                    total += len(chunk)
                    if total > MAX_MODEL_BYTES:
                        raise ValueError("The crop model download is larger than expected.")
                    temporary.write(chunk)

        if not temporary_path or temporary_path.stat().st_size < 1024 * 1024:
            raise ValueError("The crop model download was incomplete.")
        os.replace(temporary_path, MODEL_PATH)
        return MODEL_PATH
    finally:
        if temporary_path and temporary_path.exists():
            temporary_path.unlink(missing_ok=True)


def _get_session():
    global _session
    if _session is not None:
        return _session

    with _model_lock:
        if _session is None:
            import onnxruntime as ort

            model_path = _download_model()
            options = ort.SessionOptions()
            options.intra_op_num_threads = max(1, min(4, os.cpu_count() or 1))
            _session = ort.InferenceSession(
                str(model_path), sess_options=options, providers=["CPUExecutionProvider"]
            )
    return _session


def _prepare(image: Image.Image, flip: bool = False) -> np.ndarray:
    image = ImageOps.exif_transpose(image).convert("RGB")
    width, height = image.size
    if not width or not height:
        raise ValueError("The photo is empty. Take another photo.")

    scale = 256 / min(width, height)
    resized = image.resize(
        (round(width * scale), round(height * scale)), Image.Resampling.BICUBIC
    )
    left = (resized.width - 224) // 2
    top = (resized.height - 224) // 2
    resized = resized.crop((left, top, left + 224, top + 224))
    if flip:
        resized = ImageOps.mirror(resized)

    pixels = np.asarray(resized, dtype=np.float32) / 255.0
    mean = np.asarray([0.485, 0.456, 0.406], dtype=np.float32)
    std = np.asarray([0.229, 0.224, 0.225], dtype=np.float32)
    pixels = (pixels - mean) / std
    return np.transpose(pixels, (2, 0, 1))[None, ...].astype(np.float32)


def _softmax(logits: np.ndarray) -> np.ndarray:
    values = np.asarray(logits, dtype=np.float64).reshape(-1)
    if values.size != len(CLASS_NAMES):
        raise ValueError("The crop model returned an unexpected number of results.")
    values -= np.max(values)
    probabilities = np.exp(values)
    return probabilities / np.sum(probabilities)


def _family(condition: str) -> str:
    condition = condition.lower()
    if "healthy" in condition:
        return "healthy"
    if "virus" in condition or "mosaic" in condition:
        return "viral"
    if "bacterial" in condition:
        return "bacterial"
    if "mite" in condition or "insect" in condition:
        return "pest"
    return "fungal_or_leaf_spot"


def _format_prediction(label: str, score: float) -> dict:
    crop_key, condition_key = label.split("___", 1)
    condition = condition_key.replace("_", " ").strip()
    return {
        "label": label,
        "crop": CROP_NAMES.get(crop_key, crop_key),
        "condition": condition,
        "family": _family(condition_key),
        "guidance_key": GUIDANCE_KEYS.get(label),
        "score": round(float(score), 4),
    }


def diagnose_image(image: Image.Image, selected_crop: str) -> dict:
    session = _get_session()
    input_name = session.get_inputs()[0].name

    original = session.run(None, {input_name: _prepare(image)})[0]
    mirrored = session.run(None, {input_name: _prepare(image, flip=True)})[0]
    probabilities = (_softmax(original) + _softmax(mirrored)) / 2
    ranked_indexes = np.argsort(probabilities)[::-1]
    ranked_predictions = [
        _format_prediction(CLASS_NAMES[index], probabilities[index])
        for index in ranked_indexes
    ]

    supported_crop = selected_crop.lower() in {"potato", "tomato", "maize"}
    normalized_selected = "maize" if selected_crop.lower() == "corn" else selected_crop.lower()
    top_crop = ranked_predictions[0]["crop"].lower()
    crop_match = top_crop == normalized_selected
    selected_crop_predictions = [
        prediction
        for prediction in ranked_predictions
        if prediction["crop"].lower() == normalized_selected
    ][:3]

    if not supported_crop:
        selected_crop_predictions = []
    other_crop_prediction = ranked_predictions[0] if supported_crop and not crop_match else None

    return {
        "success": True,
        "predictions": selected_crop_predictions,
        "selected_crop_supported": supported_crop,
        "top_prediction_matches_selected_crop": crop_match,
        "other_crop_prediction": other_crop_prediction,
        "model": "Plant disease ViT-B/16 ONNX, field-photo screening",
        "model_score_note": "Scores rank the model's candidates; they are not calibrated probabilities.",
        "message": (
            "This is a visual screening result. The model covers 38 leaf classes "
            "from 14 crops and may miss local diseases, pests, nutrient issues, "
            "root problems, or water stress. Confirm locally before treatment."
        ),
    }
