"""
Telemetry gateway: HTTP -> Kafka bridge.

The Godot game POSTs JSON event batches here; we validate lightly and route
each event to the right Kafka topic, keyed by player_id (preserving the
per-player ordering the cheat detector depends on).

Why a gateway instead of Kafka from the game client?
  - Game clients shouldn't hold broker credentials or be trusted producers.
  - One place to authenticate, rate-limit, validate, and enrich events.
  - This mirrors production telemetry architecture (client -> ingest edge -> bus).
"""

import json
import os

from fastapi import FastAPI, Request
from kafka import KafkaProducer

BOOTSTRAP = os.environ.get("KAFKA_BOOTSTRAP", "localhost:9092")

TOPIC_MAP = {
    "player_join": "player-events",
    "player_logout": "player-events",
    "kill": "player-events",
    "death": "player-events",
    "level_complete": "player-events",
    "purchase": "purchases",
    "match_result": "matches",
    "chat_message": "chat",
}

app = FastAPI(title="Game Telemetry Gateway")
producer: KafkaProducer | None = None


@app.on_event("startup")
def startup() -> None:
    global producer
    producer = KafkaProducer(
        bootstrap_servers=BOOTSTRAP,
        key_serializer=lambda k: k.encode("utf-8"),
        value_serializer=lambda v: json.dumps(v).encode("utf-8"),
        acks="all",
        linger_ms=20,
        retries=5,
    )


@app.on_event("shutdown")
def shutdown() -> None:
    if producer:
        producer.flush()
        producer.close()


@app.post("/events")
async def ingest(request: Request):
    body = await request.json()
    events = body if isinstance(body, list) else [body]

    accepted, rejected = 0, 0
    for ev in events:
        if not isinstance(ev, dict):
            rejected += 1
            continue
        topic = TOPIC_MAP.get(ev.get("event_type", ""))
        pid = ev.get("player_id")
        if topic is None or not pid:
            rejected += 1
            continue
        producer.send(topic, key=pid, value=ev)
        accepted += 1

    return {"accepted": accepted, "rejected": rejected}


@app.get("/health")
def health():
    return {"status": "ok"}
