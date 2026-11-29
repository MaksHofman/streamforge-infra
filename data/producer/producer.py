"""Synthetic order event generator for the StreamForge data pipeline.

Events are deterministic for a given (run_id, index), so retries and tests do
not create duplicate logical orders. The producer imports Kafka only inside
``send_events`` so the event-schema tests do not require a broker or the
kafka-python package.
"""

from __future__ import annotations

import argparse
import json
import os
import random
import time
import uuid
from datetime import datetime, timezone
from typing import Iterable, Iterator

PRODUCTS = (
    "keyboard",
    "mouse",
    "monitor",
    "headset",
    "webcam",
    "dock",
    "ssd",
    "router",
)
CURRENCIES = ("EUR", "USD", "GBP")
STATUSES = ("created", "paid", "shipped")


def _iso(event_time: datetime) -> str:
    return event_time.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def make_order(run_id: str, index: int, now: datetime | None = None) -> dict:
    """Build one deterministic synthetic order event."""
    rng = random.Random(f"{run_id}:{index}")
    event_time = now or datetime.now(timezone.utc)
    return {
        "order_id": str(uuid.uuid5(uuid.NAMESPACE_URL, f"streamforge/orders/{run_id}/{index}")),
        "customer_id": f"cust-{rng.randint(1, 500):04d}",
        "product_id": rng.choice(PRODUCTS),
        "quantity": rng.randint(1, 5),
        "unit_price": round(rng.uniform(5.0, 500.0), 2),
        "currency": rng.choice(CURRENCIES),
        "status": rng.choice(STATUSES),
        "event_time": _iso(event_time),
        "run_id": run_id,
        "source": "streamforge-producer",
    }


def generate_orders(run_id: str, count: int, now: datetime | None = None) -> Iterator[dict]:
    for index in range(count):
        yield make_order(run_id, index, now=now)


def _tracer():
    """Optional OTLP tracing; disabled unless OTEL_EXPORTER_OTLP_ENDPOINT is set."""
    endpoint = os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT")
    if not endpoint:
        return None
    try:
        from opentelemetry import trace
        from opentelemetry.exporter.otlp.proto.grpc.trace_exporter import OTLPSpanExporter
        from opentelemetry.sdk.resources import Resource
        from opentelemetry.sdk.trace import TracerProvider
        from opentelemetry.sdk.trace.export import BatchSpanProcessor

        resource = Resource.create(
            {"service.name": os.getenv("OTEL_SERVICE_NAME", "streamforge-producer")}
        )
        provider = TracerProvider(resource=resource)
        provider.add_span_processor(
            BatchSpanProcessor(OTLPSpanExporter(endpoint=endpoint, insecure=True))
        )
        trace.set_tracer_provider(provider)
        return trace.get_tracer("streamforge.producer")
    except Exception:  # pragma: no cover - tracing must never break ingestion
        return None


def send_events(
    events: Iterable[dict],
    bootstrap: str,
    topic: str,
    rate: float = 0.0,
    tracer=None,
) -> int:
    from kafka import KafkaProducer

    producer = KafkaProducer(
        bootstrap_servers=bootstrap,
        value_serializer=lambda value: json.dumps(value).encode("utf-8"),
        acks="all",
        retries=3,
        linger_ms=20,
    )
    sent = 0
    try:
        for event in events:
            if tracer is not None:
                with tracer.start_as_current_span("produce_order") as span:
                    span.set_attribute("messaging.destination", topic)
                    span.set_attribute("order.id", event["order_id"])
                    producer.send(topic, event)
            else:
                producer.send(topic, event)
            sent += 1
            if rate > 0:
                time.sleep(1.0 / rate)
        producer.flush()
    finally:
        producer.close()
    return sent


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Generate synthetic StreamForge orders")
    parser.add_argument("--bootstrap", default=os.getenv("KAFKA_BOOTSTRAP", "localhost:9092"))
    parser.add_argument("--topic", default=os.getenv("KAFKA_TOPIC", "orders"))
    parser.add_argument("--count", type=int, default=100)
    parser.add_argument("--rate", type=float, default=0.0, help="events per second; 0 = no delay")
    parser.add_argument("--run-id", default="")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args(argv)

    if args.count < 0:
        parser.error("--count must be >= 0")

    run_id = args.run_id or uuid.uuid4().hex[:12]
    events = list(generate_orders(run_id, args.count))

    if args.dry_run:
        print(json.dumps({"run_id": run_id, "produced": len(events), "sample": events[:1]}))
        return 0

    tracer = _tracer()
    sent = send_events(events, args.bootstrap, args.topic, rate=args.rate, tracer=tracer)
    print(json.dumps({"run_id": run_id, "produced": sent, "topic": args.topic}), flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
