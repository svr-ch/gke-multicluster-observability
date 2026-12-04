"""Web Application A - stateless "storefront" microservice.

Demonstrates:
  * structured JSON logs (parsed by the GKE logging agent -> Cloud Logging -> BigQuery)
  * request latency / status fields used by the Grafana + BigQuery dashboards
  * Cloud Trace via OpenTelemetry (spans propagate to App B)
  * Error Reporting (ERROR logs with a stack trace are grouped automatically)
  * config from ConfigMap and a secret from Secret Manager (via Workload Identity)
"""
import json
import logging
import math
import os
import random
import sys
import time
import traceback

import requests
from flask import Blueprint, Flask, g, jsonify, request
from werkzeug.exceptions import HTTPException

APP_NAME = "app-a"
BASE_PATH = os.getenv("BASE_PATH", "").rstrip("/")
PROJECT_ID = os.getenv("GOOGLE_CLOUD_PROJECT", "")
CLUSTER = os.getenv("CLUSTER_NAME", "local")
REGION = os.getenv("REGION", "local")
POD = os.getenv("POD_NAME", os.getenv("HOSTNAME", "local"))
NODE = os.getenv("NODE_NAME", "local")
GREETING = os.getenv("GREETING", "Hello from Web Application A")
ERROR_RATE = float(os.getenv("ERROR_RATE", "0.02"))
APP_B_URL = os.getenv("APP_B_URL", "http://app-b.web-apps.svc.cluster.local:8080/app-b")
SECRET_NAME = os.getenv("SECRET_NAME", "")  # e.g. app-a-api-key
VERSION = os.getenv("APP_VERSION", "1.0.0")


# --------------------------------------------------------------------------- logging
def log(severity: str, message: str, **fields):
    """Write one JSON line to stdout. GKE's agent turns it into a structured LogEntry."""
    entry = {
        "severity": severity,
        "message": message,
        "app": APP_NAME,
        "version": VERSION,
        "cluster": CLUSTER,
        "region": REGION,
        "pod": POD,
        "node": NODE,
    }
    trace_id = getattr(g, "trace_id", None) if _has_request_ctx() else None
    if trace_id and PROJECT_ID:
        entry["logging.googleapis.com/trace"] = f"projects/{PROJECT_ID}/traces/{trace_id}"
    entry.update(fields)
    sys.stdout.write(json.dumps(entry, default=str) + "\n")
    sys.stdout.flush()


def _has_request_ctx():
    from flask import has_request_context

    return has_request_context()


logging.getLogger("werkzeug").setLevel(logging.WARNING)


# --------------------------------------------------------------------------- tracing
def setup_tracing(app):
    if os.getenv("ENABLE_TRACING", "false").lower() != "true":
        return
    try:
        from opentelemetry import trace
        from opentelemetry.exporter.cloud_trace import CloudTraceSpanExporter
        from opentelemetry.instrumentation.flask import FlaskInstrumentor
        from opentelemetry.instrumentation.requests import RequestsInstrumentor
        from opentelemetry.sdk.resources import Resource
        from opentelemetry.sdk.trace import TracerProvider
        from opentelemetry.sdk.trace.export import BatchSpanProcessor

        provider = TracerProvider(
            resource=Resource.create({"service.name": APP_NAME, "k8s.cluster.name": CLUSTER})
        )
        provider.add_span_processor(BatchSpanProcessor(CloudTraceSpanExporter(project_id=PROJECT_ID or None)))
        trace.set_tracer_provider(provider)
        FlaskInstrumentor().instrument_app(app, excluded_urls="healthz")
        RequestsInstrumentor().instrument()
        log("INFO", "Cloud Trace exporter enabled")
    except Exception as exc:  # tracing must never break the app
        log("WARNING", f"Tracing disabled: {exc}")


def current_trace_id():
    try:
        from opentelemetry import trace

        ctx = trace.get_current_span().get_span_context()
        if ctx.is_valid:
            return format(ctx.trace_id, "032x")
    except Exception:
        pass
    header = request.headers.get("X-Cloud-Trace-Context", "")
    return header.split("/")[0] if header else None


# --------------------------------------------------------------------------- secret
def load_secret():
    if not SECRET_NAME or not PROJECT_ID:
        return None
    try:
        from google.cloud import secretmanager

        client = secretmanager.SecretManagerServiceClient()
        name = f"projects/{PROJECT_ID}/secrets/{SECRET_NAME}/versions/latest"
        value = client.access_secret_version(name=name).payload.data.decode()
        log("INFO", "Loaded secret from Secret Manager", secret=SECRET_NAME)
        return value
    except Exception as exc:
        log("WARNING", f"Could not read secret {SECRET_NAME}: {exc}")
        return None


# --------------------------------------------------------------------------- app
app = Flask(__name__)
bp = Blueprint("app_a", __name__)
setup_tracing(app)
API_KEY = load_secret()


@app.before_request
def _start_timer():
    g.start = time.perf_counter()
    g.trace_id = current_trace_id()


@app.after_request
def _access_log(response):
    if request.path.endswith("/healthz"):
        return response
    latency_ms = (time.perf_counter() - g.start) * 1000
    severity = "ERROR" if response.status_code >= 500 else "WARNING" if response.status_code >= 400 else "INFO"
    log(
        severity,
        f"{request.method} {request.path} {response.status_code}",
        log_type="access",
        http_method=request.method,
        path=request.path,
        status=response.status_code,
        latency_ms=round(latency_ms, 2),
        user_agent=request.headers.get("User-Agent", ""),
        client_ip=request.headers.get("X-Forwarded-For", request.remote_addr),
    )
    response.headers["X-Served-By"] = f"{CLUSTER}/{POD}"
    return response


@app.errorhandler(Exception)
def _unhandled(exc):
    if isinstance(exc, HTTPException):  # 404/405 are client errors, not crashes
        return exc
    # A stack trace in "message" at ERROR severity is picked up by Error Reporting
    log("ERROR", traceback.format_exc(), log_type="exception", path=request.path,
        **{"serviceContext": {"service": APP_NAME, "version": VERSION}})
    return jsonify(error=str(exc), served_by=f"{CLUSTER}/{POD}"), 500


@bp.route("/")
def index():
    return jsonify(
        app=APP_NAME,
        message=GREETING,
        cluster=CLUSTER,
        region=REGION,
        pod=POD,
        node=NODE,
        version=VERSION,
        secret_loaded=API_KEY is not None,
    )


@bp.route("/healthz")
def healthz():
    return "ok", 200


@bp.route("/api/products")
def products():
    """Normal endpoint with realistic latency and a configurable error rate."""
    time.sleep(random.lognormvariate(math.log(0.03), 0.6))  # ~30 ms median, long tail
    if random.random() < ERROR_RATE:
        raise RuntimeError("Inventory backend timeout (simulated)")
    return jsonify(items=[{"sku": f"SKU-{i}", "price": round(random.uniform(5, 99), 2)} for i in range(5)])


@bp.route("/api/slow")
def slow():
    ms = int(request.args.get("ms", random.randint(300, 1500)))
    time.sleep(min(ms, 10000) / 1000)
    return jsonify(slept_ms=ms)


@bp.route("/api/error")
def error():
    raise ValueError("Deliberate failure for the Error Reporting demo")


@bp.route("/api/cpu")
def cpu():
    """Burns CPU so the HPA scales out during a load test."""
    seconds = float(request.args.get("seconds", 0.5))
    end = time.time() + min(seconds, 5)
    n = 0
    while time.time() < end:
        n += sum(i * i for i in range(1000))
    return jsonify(burned_seconds=seconds)


@bp.route("/api/checkout", methods=["GET", "POST"])
def checkout():
    """Calls App B (east-west traffic, one trace across both services)."""
    resp = requests.post(f"{APP_B_URL}/orders", json={"sku": "SKU-1", "qty": 1}, timeout=5)
    return jsonify(checkout="ok" if resp.ok else "failed", app_b_status=resp.status_code,
                   app_b=resp.json() if resp.headers.get("content-type", "").startswith("application/json") else None), (
        200 if resp.ok else 502)


app.register_blueprint(bp, url_prefix=BASE_PATH or None)
log("INFO", "app-a started", base_path=BASE_PATH or "/")

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.getenv("PORT", "8080")))
