# Warzone Lite — Godot 4 Battle Royale + Kafka Telemetry

A lightweight 3D battle royale built in **Godot 4** (free, ~100MB engine,
built-in physics, easily runs 1080p) that streams live gameplay telemetry
into the Kafka game-analytics pipeline.

```
 Godot game (you + 23 bots)          telemetry-gateway (FastAPI)
 ┌─────────────────────────┐  HTTP   ┌──────────────────────────┐
 │ kill / death / purchase │ ──────► │ validate + route + key   │
 │ match_result / chat     │  JSON   │ by player_id             │
 └─────────────────────────┘ batches └──────┬───────────────────┘
                                            ▼ Kafka
                          player-events / purchases / matches / chat
                                            │
                     (existing pipeline: aggregator, cheat-detector,
                      Postgres, Grafana — unchanged)
```

## What's in the game

- **First-person controller**: WASD + mouse, sprint (Shift), jump (Space),
  hitscan rifle (LMB) with spread and 2x headshot damage
- **Physics**: RigidBody3D crates you can shoot and shove around;
  shots apply impulses at the hit point
- **23 AI bots** with wander/engage states, line-of-sight checks, and
  strafing. ~13% are **cheater bots** (red) with 95% accuracy, 90% headshot
  rate, and rapid fire — built to trip your Kafka cheat detector
- **Shrinking zone** dealing damage outside the circle, phase-based like
  Warzone's gas
- **Buy stations** (glowing green pillars): press E nearby to buy armor —
  emits a real `purchase` event ($4.99) so your revenue dashboard moves
- **Match flow**: win by being last alive; every match emits `match_result`
  with placement and duration
- **1080p Forward+ rendering**: procedural sky, filmic tonemapping, SSAO,
  glow, fog, real-time shadows

## Setup

### 1. Run the pipeline + gateway

Add this service to your existing pipeline's `docker-compose.yml`
(same file as Kafka/Postgres/Grafana), then `docker compose up --build`:

```yaml
  telemetry-gateway:
    build: ./telemetry-gateway        # copy the telemetry-gateway/ folder in
    container_name: telemetry-gateway
    ports:
      - "8000:8000"
    depends_on:
      kafka-init:
        condition: service_completed_successfully
    environment:
      KAFKA_BOOTSTRAP: kafka:19092
```

(You can also run it bare-metal: `pip install -r requirements.txt &&
uvicorn gateway:app --port 8000` with `KAFKA_BOOTSTRAP=localhost:9092`.)

Tip: with the game producing real events, you may want to stop the
simulator from the original pipeline: `docker compose stop producer`.

### 2. Run the game

1. Download Godot 4.3+ (standard build) from godotengine.org — no install,
   it's a single executable
2. Open Godot → Import → select the `godot/` folder's `project.godot`
3. Press F5 (Run)

The game works fine with the gateway down — telemetry is fire-and-forget.

### Controls

| Key | Action |
|-----|--------|
| WASD / mouse | Move / look |
| LMB | Shoot |
| Shift / Space | Sprint / jump |
| E | Buy armor at a buy station |
| Esc | Release mouse |
| R | Restart after match ends |

## Watch it flow

- Grafana (localhost:3000): kills/deaths, revenue when you buy armor,
  toxic chat from bots trash-talking after kills
- Cheat alerts: red bots rack up impossible headshot rates —
  watch `docker exec -it kafka /opt/kafka/bin/kafka-console-consumer.sh
  --bootstrap-server localhost:19092 --topic cheat-alerts`

## Design decisions

- **World built in code, not scene files**: everything (lighting, terrain,
  cover, bots) is constructed in `main.gd`, so the whole game is readable,
  diffable text — and easy for you to modify without touching the editor.
- **Gateway instead of Kafka-from-client**: game clients should never hold
  broker credentials. The HTTP edge validates, rate-limits, and keys events
  by `player_id` — same partition-ordering guarantee your cheat detector
  relies on. This mirrors real studio telemetry architecture.
- **Batched fire-and-forget telemetry**: events queue in-game and flush
  every 2s; a dead gateway never blocks a frame.

## Roadmap to "more Warzone"

1. **Real multiplayer**: Godot's high-level multiplayer (ENet) with a
   headless authoritative server (`godot --headless`); the server, not
   clients, emits telemetry — making kill events trustworthy
2. **Better world**: swap procedural boxes for a Blender/asset-pack map,
   add a NavigationRegion3D so bots pathfind around cover
3. **Loadout depth**: weapon classes (ADS, recoil patterns, TTK per weapon
   → `weapon` field already flows to Kafka for per-weapon analytics)
4. **Gulag**: on first death, a 1v1 respawn duel — fun `match_result` data
5. **Live-ops loop**: use pipeline aggregates to auto-tune the game
   (e.g., a consumer that adjusts bot difficulty from the K/D metric)
