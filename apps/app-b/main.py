"""Web Application B - stateless "orders" API that publishes events to Pub/Sub.

All routes live under BASE_PATH (default /app-b) so the global load balancer can
route /app-b/* here without URL rewriting.
"""
import json
import os
import random
import sys
import time
import traceback
import uuid

from flask import Blueprint, Flask, g, has_request_context, jsonify, request
from werkzeug.exceptions import HTTPException

APP_NAME = "app-b"
BASE_PATH = os.getenv("BASE_PATH", "/app-b").rstrip("/")
PROJECT_ID = os.getenv("GOOGLE_CLOUD_PROJECT", "")
CLUSTER = os.getenv("CLUSTER_NAME", "local")
REGION = os.getenv("REGION", "local")
POD = os.getenv("POD_NAME", os.getenv("HOSTNAME", "local"))
NODE = os.getenv("NODE_NAME", "local")
TOPIC = os.getenv("PUBSUB_TOPIC", "")  # e.g. orders
ERROR_RATE = float(os.getenv("ERROR_RATE", "0.01"))
VERSION = os.getenv("APP_VERSION", "1.0.0")


def log(severity, message, **fields):
    entry = {"severity": severity, "message": message, "app": APP_NAME, "version": VERSION,
             "cluster": CLUSTER, "region": REGION, "pod": POD, "node": NODE}
    trace_id = getattr(g, "trace_id", None) if has_request_context() else None
    if trace_id and PROJECT_ID:
        entry["logging.googleapis.com/trace"] = f"projects/{PROJECT_ID}/traces/{trace_id}"
    entry.update(fields)
    sys.stdout.write(json.dumps(entry, default=str) + "\n")
    sys.stdout.flush()


def setup_tracing(app):
    if os.getenv("ENABLE_TRACING", "false").lower() != "true":
        return
    try:
        from opentelemetry import trace
        from opentelemetry.exporter.cloud_trace import CloudTraceSpanExporter
        from opentelemetry.instrumentation.flask import FlaskInstrumentor
        from opentelemetry.sdk.resources import Resource
        from opentelemetry.sdk.trace import TracerProvider
        from opentelemetry.sdk.trace.export import BatchSpanProcessor

        provider = TracerProvider(resource=Resource.create({"service.name": APP_NAME, "k8s.cluster.name": CLUSTER}))
        provider.add_span_processor(BatchSpanProcessor(CloudTraceSpanExporter(project_id=PROJECT_ID or None)))
        trace.set_tracer_provider(provider)
        FlaskInstrumentor().instrument_app(app, excluded_urls="healthz")
        log("INFO", "Cloud Trace exporter enabled")
    except Exception as exc:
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


_publisher = None


def publisher():
    global _publisher
    if _publisher is None and TOPIC and PROJECT_ID:
        from google.cloud import pubsub_v1

        _publisher = pubsub_v1.PublisherClient()
    return _publisher


app = Flask(__name__)
bp = Blueprint("app_b", __name__)
setup_tracing(app)
ORDERS_SEEN = 0  # per-pod counter only; the service itself is stateless


@app.before_request
def _start():
    g.start = time.perf_counter()
    g.trace_id = current_trace_id()


@app.after_request
def _access_log(response):
    if request.path.endswith("/healthz"):
        return response
    latency_ms = (time.perf_counter() - g.start) * 1000
    severity = "ERROR" if response.status_code >= 500 else "WARNING" if response.status_code >= 400 else "INFO"
    log(severity, f"{request.method} {request.path} {response.status_code}", log_type="access",
        http_method=request.method, path=request.path, status=response.status_code,
        latency_ms=round(latency_ms, 2), user_agent=request.headers.get("User-Agent", ""),
        client_ip=request.headers.get("X-Forwarded-For", request.remote_addr))
    response.headers["X-Served-By"] = f"{CLUSTER}/{POD}"
    return response


@app.errorhandler(Exception)
def _unhandled(exc):
    if isinstance(exc, HTTPException):  # 404/405 are client errors, not crashes
        return exc
    log("ERROR", traceback.format_exc(), log_type="exception", path=request.path,
        **{"serviceContext": {"service": APP_NAME, "version": VERSION}})
    return jsonify(error=str(exc), served_by=f"{CLUSTER}/{POD}"), 500


@bp.route("/")
def index():
    return jsonify(app=APP_NAME, message="Hello from Web Application B (orders)", cluster=CLUSTER,
                   region=REGION, pod=POD, node=NODE, version=VERSION, pubsub_topic=TOPIC or None)


@bp.route("/healthz")
def healthz():
    return "ok", 200


@bp.route("/orders", methods=["GET"])
def list_orders():
    return jsonify(orders_seen_by_this_pod=ORDERS_SEEN, pod=POD)


@bp.route("/orders", methods=["POST"])
def create_order():
    global ORDERS_SEEN
    body = request.get_json(silent=True) or {}
    time.sleep(random.uniform(0.01, 0.08))
    if random.random() < ERROR_RATE:
        raise ConnectionError("Payment gateway unreachable (simulated)")
    order = {"order_id": str(uuid.uuid4()), "sku": body.get("sku", "SKU-0"), "qty": int(body.get("qty", 1)),
             "cluster": CLUSTER, "ts": time.time()}
    published = False
    pub = publisher()
    if pub:
        topic_path = pub.topic_path(PROJECT_ID, TOPIC)
        message_id = pub.publish(topic_path, json.dumps(order).encode(), app=APP_NAME).result(timeout=5)
        order["message_id"] = message_id
        published = True
    ORDERS_SEEN += 1
    log("INFO", "order created", log_type="business_event", order_id=order["order_id"], published=published)
    return jsonify(order=order, published=published), 201


app.register_blueprint(bp, url_prefix=BASE_PATH or None)
log("INFO", "app-b started", base_path=BASE_PATH or "/")

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.getenv("PORT", "8080")))
