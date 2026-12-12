
from flask import Flask, jsonify, request
from flask_cors import CORS
import sqlite3
from pathlib import Path

app = Flask(__name__)
CORS(app)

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
