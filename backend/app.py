
from flask import Flask, jsonify, request
from flask_cors import CORS
import sqlite3
from pathlib import Path

app = Flask(__name__)
CORS(app)
app.config["MAX_CONTENT_LENGTH"] = 8 * 1024 * 1024

# Database file
DB_PATH = Path(__file__).parent / "krishiai.db"


# Connect to database
def get_db_connection():
    conn = sqlite3.connect(DB_PATH)
    conn.row_factory = sqlite3.Row
    return conn


# Create farms table if it does not exist
def init_db():
    conn = get_db_connection()

    conn.execute("""
        CREATE TABLE IF NOT EXISTS farms (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            area REAL NOT NULL,
            unit TEXT NOT NULL,
            location TEXT,
            crop TEXT
        )
    """)

    conn.commit()
    conn.close()


init_db()


# Home
@app.route("/")
def home():
    return jsonify({
        "app": "KrishiAI Backend",
        "status": "running",
        "message": "Welcome to KrishiAI API"
    })


# Health check
@app.route("/api/health")
def health():
    return jsonify({
        "backend": "KrishiAI",
        "status": "healthy",
        "message": "Backend is working properly"
    })


# API information
@app.route("/api/info")
def info():
    return jsonify({
        "name": "KrishiAI",
        "version": "1.0.0",
        "description": "Smart Farming Assistant API",
        "features": [
            "Farm Management",
            "Crop Doctor",
            "Soil Analysis",
            "Water Analysis",
            "Weather Information",
            "AI Farming Assistant"
        ]
    })


# POST: Screen a crop leaf photo with the local image model
@app.route("/api/crop/diagnose", methods=["POST"])
def diagnose_crop_photo():
    image_file = request.files.get("image")
    crop = str(request.form.get("crop", "other")).strip().lower()

    if image_file is None:
        return jsonify({"success": False, "message": "Attach a leaf photo first."}), 400

    try:
        from PIL import Image, ImageOps, UnidentifiedImageError
        from crop_diagnosis import diagnose_image
    except ImportError:
        app.logger.exception("Crop photo model dependencies are missing")
        return jsonify({
            "success": False,
            "message": "Photo analysis is not installed yet. In the backend folder run: .\\venv\\Scripts\\python.exe -m pip install -r requirements.txt",
        }), 503

    try:
        image = Image.open(image_file.stream)
        image = ImageOps.exif_transpose(image).convert("RGB")
        if image.width * image.height > 20_000_000:
            return jsonify({
                "success": False,
                "message": "This photo is too large. Choose a smaller photo and try again.",
            }), 400

        result = diagnose_image(image, crop)
        return jsonify(result)
    except UnidentifiedImageError:
        return jsonify({
            "success": False,
            "message": "That file is not a supported image. Choose a clear JPG or PNG photo.",
        }), 400
    except Exception:
        app.logger.exception("Crop photo analysis failed")
        return jsonify({
            "success": False,
            "message": "Photo analysis could not finish. On first use, the computer running Flask needs internet to download the model. Check the Flask terminal for details, then try again.",
        }), 503


# POST: Generate local, context-aware field checks and label-grounded advice.
@app.route("/api/crop/field-advice", methods=["POST"])
def crop_field_advice():
    data = request.get_json(silent=True) or {}
    if not isinstance(data, dict):
        return jsonify({"success": False, "message": "Send field details as JSON."}), 400

    crop = str(data.get("crop", "other")).strip().lower()
    allowed_crops = {"rice", "wheat", "potato", "tomato", "maize", "cotton", "other"}
    if crop not in allowed_crops:
        return jsonify({"success": False, "message": "Choose a supported crop."}), 400

    soil_state = str(data.get("soil_state", "normal")).strip().lower()
    if soil_state not in {"dry", "normal", "wet"}:
        soil_state = "normal"
    raw_symptoms = data.get("symptoms", [])
    if not isinstance(raw_symptoms, list):
        raw_symptoms = []
    symptoms = [str(item)[:40] for item in raw_symptoms[:9]]
    language = str(data.get("language", "en")).strip().lower()
    if language not in {"en", "bn", "hi"}:
        language = "en"
    diagnosis = data.get("diagnosis")
    if not isinstance(diagnosis, dict):
        diagnosis = None

    try:
        from crop_advice import CropAdviceUnavailable, generate_crop_advice

        advice = generate_crop_advice(
            crop=crop,
            soil_state=soil_state,
            symptoms=symptoms,
            crop_stage=str(data.get("crop_stage", ""))[:180],
            language=language,
            diagnosis=diagnosis,
        )
        return jsonify({"success": True, **advice})
    except ImportError:
        app.logger.exception("Crop advice module could not be loaded")
        return jsonify({"success": False, "message": "Local crop advice is not installed."}), 503
    except CropAdviceUnavailable as error:
        app.logger.warning("Local crop advice unavailable: %s", error)
        return jsonify({
            "success": False,
            "message": (
                "Local AI advice is not ready. Install and start Ollama, then "
                "download the qwen2.5:3b model. The photo screening result is "
                "still available."
            ),
        }), 503
    except Exception:
        app.logger.exception("Local crop advice failed")
        return jsonify({"success": False, "message": "Field advice could not be generated. Try again."}), 503


@app.errorhandler(413)
def uploaded_photo_too_large(_error):
    return jsonify({
        "success": False,
        "message": "The photo is over 8 MB. Choose a smaller photo and try again.",
    }), 413


# GET: Retrieve all farms
@app.route("/api/farms", methods=["GET"])
def get_farms():
    conn = get_db_connection()

    rows = conn.execute(
        "SELECT * FROM farms ORDER BY id DESC"
    ).fetchall()

    conn.close()

    farms = [dict(row) for row in rows]

    return jsonify({
        "success": True,
        "total_farms": len(farms),
        "farms": farms
    })


# POST: Add a new farm
@app.route("/api/farms", methods=["POST"])
def add_farm():
    data = request.get_json(silent=True)

    if not data:
        return jsonify({
            "success": False,
            "message": "Please send farm data in JSON format"
        }), 400

    name = str(data.get("name", "")).strip()
    unit = str(data.get("unit", "Acre")).strip()
    location = str(data.get("location", "")).strip()
    crop = str(data.get("crop", "")).strip()

    try:
        area = float(data.get("area"))

        if area <= 0:
            raise ValueError

    except (TypeError, ValueError):
        return jsonify({
            "success": False,
            "message": "Farm area must be a positive number"
        }), 400

    if not name or not unit:
        return jsonify({
            "success": False,
            "message": "Farm name and unit are required"
        }), 400

    conn = get_db_connection()

    cursor = conn.execute("""
        INSERT INTO farms (name, area, unit, location, crop)
        VALUES (?, ?, ?, ?, ?)
    """, (name, area, unit, location, crop))

    conn.commit()

    farm_id = cursor.lastrowid

    farm = conn.execute(
        "SELECT * FROM farms WHERE id = ?",
        (farm_id,)
    ).fetchone()

    conn.close()

    return jsonify({
        "success": True,
        "message": "Farm saved successfully",
        "farm": dict(farm)
    }), 201


# PUT: Update an existing farm
@app.route("/api/farms/<int:farm_id>", methods=["PUT"])
def update_farm(farm_id):
    data = request.get_json(silent=True)

    if not data:
        return jsonify({
            "success": False,
            "message": "Please send farm data in JSON format"
        }), 400

    name = str(data.get("name", "")).strip()
    unit = str(data.get("unit", "")).strip()
    location = str(data.get("location", "")).strip()
    crop = str(data.get("crop", "")).strip()

    try:
        area = float(data.get("area"))

        if area <= 0:
            raise ValueError

    except (TypeError, ValueError):
        return jsonify({
            "success": False,
            "message": "Farm area must be a positive number"
        }), 400

    if not name or not unit:
        return jsonify({
            "success": False,
            "message": "Farm name and unit are required"
        }), 400

    conn = get_db_connection()

    existing_farm = conn.execute(
        "SELECT * FROM farms WHERE id = ?",
        (farm_id,)
    ).fetchone()

    if existing_farm is None:
        conn.close()
        return jsonify({
            "success": False,
            "message": "Farm not found"
        }), 404

    conn.execute("""
        UPDATE farms
        SET name = ?, area = ?, unit = ?, location = ?, crop = ?
        WHERE id = ?
    """, (name, area, unit, location, crop, farm_id))

    conn.commit()

    updated_farm = conn.execute(
        "SELECT * FROM farms WHERE id = ?",
        (farm_id,)
    ).fetchone()

    conn.close()

    return jsonify({
        "success": True,
        "message": "Farm updated successfully",
        "farm": dict(updated_farm)
    })


# DELETE: Delete an existing farm
@app.route("/api/farms/<int:farm_id>", methods=["DELETE"])
def delete_farm(farm_id):
    conn = get_db_connection()

    existing_farm = conn.execute(
        "SELECT * FROM farms WHERE id = ?",
        (farm_id,)
    ).fetchone()

    if existing_farm is None:
        conn.close()
        return jsonify({
            "success": False,
            "message": "Farm not found"
        }), 404

    conn.execute(
        "DELETE FROM farms WHERE id = ?",
        (farm_id,)
    )

    conn.commit()
    conn.close()

    return jsonify({
        "success": True,
        "message": "Farm deleted successfully",
        "deleted_id": farm_id
    })


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000, debug=True)
