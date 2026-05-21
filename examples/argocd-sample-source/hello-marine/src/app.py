"""
hello-marine — Sample Web Application for ArgoCD GitOps Demo
Marine-themed Flask app with health check, metrics, and version endpoint
"""
import os
import time
import socket
from flask import Flask, jsonify, request

app = Flask(__name__)

# Config from environment
APP_ENV = os.getenv("APP_ENV", "development")
APP_VERSION = os.getenv("APP_VERSION", "v1.0.0")
HOSTNAME = socket.gethostname()
START_TIME = time.time()

@app.route("/")
def home():
    return f"""
    <html>
    <head><title>Hello Marine 🐠</title>
    <style>
      body {{ font-family: system-ui; max-width: 600px; margin: 80px auto; text-align: center; background: #0a1929; color: #58a6ff; }}
      h1 {{ font-size: 3em; }} .badge {{ display: inline-block; padding: 4px 12px; border-radius: 12px; margin: 4px; }}
      .env-prod {{ background: #238636; color: white; }}
      .env-staging {{ background: #d29922; color: white; }}
      .env-dev {{ background: #30363d; color: #58a6ff; }}
      .info {{ margin-top: 32px; color: #8b949e; font-size: 0.9em; }}
    </style></head>
    <body>
      <h1>🐠 Hello Marine!</h1>
      <p>ArgoCD GitOps Demo Application</p>
      <div>
        <span class="badge env-{APP_ENV}">{APP_ENV}</span>
        <span class="badge" style="background:#3fb950;color:#0a1929">{APP_VERSION}</span>
      </div>
      <div class="info">
        <p>Pod: {HOSTNAME}</p>
        <p>Uptime: {time.time() - START_TIME:.0f}s</p>
      </div>
    </body></html>"""

@app.route("/healthz")
def healthz():
    return jsonify({"status": "healthy", "env": APP_ENV, "hostname": HOSTNAME}), 200

@app.route("/readyz")
def readyz():
    return jsonify({"status": "ready"}), 200

@app.route("/api/version")
def version():
    return jsonify({
        "version": APP_VERSION,
        "environment": APP_ENV,
        "hostname": HOSTNAME,
        "uptime_seconds": int(time.time() - START_TIME)
    })

@app.route("/api/metrics")
def metrics():
    return app.response_class(
        f"# HELP hello_marine_uptime_seconds Application uptime\n"
        f"# TYPE hello_marine_uptime_seconds gauge\n"
        f"hello_marine_uptime_seconds {int(time.time() - START_TIME)}\n"
        f"hello_marine_info{{version=\"{APP_VERSION}\",env=\"{APP_ENV}\"}} 1\n",
        mimetype="text/plain"
    )

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
