import json

from pyspark.sql import SparkSession
from pyspark.sql.types import StringType, StructField, StructType

from transforms import parse_orders

SPARK = (
    SparkSession.builder.master("local[1]")
    .appName("streamforge-transform-tests")
    .config("spark.ui.enabled", "false")
    .getOrCreate()
)

RAW_SCHEMA = StructType([StructField("value", StringType(), True)])


def _order(order_id: str, event_time: str = "2026-11-29T12:00:00Z", **overrides):
    event = {
        "order_id": order_id,
        "customer_id": "cust-0001",
        "product_id": "keyboard",
        "quantity": 2,
        "unit_price": 49.99,
        "currency": "EUR",
        "status": "paid",
        "event_time": event_time,
        "run_id": "run-1",
        "source": "test",
    }
    event.update(overrides)
    return json.dumps(event)


def test_parse_orders_deduplicates_and_adds_date():
    raw = SPARK.createDataFrame(
        [
            (_order("o-1"),),
            (_order("o-1"),),  # duplicate
            (_order("o-2", event_time="2026-11-30T23:59:59Z"),),
            ("not-json",),
            (_order("o-3", event_time="not-a-date"),),
        ],
        RAW_SCHEMA,
    )

    result = parse_orders(raw)
    rows = result.collect()

    assert result.count() == 2
    by_id = {row.order_id: row for row in rows}
    assert set(by_id) == {"o-1", "o-2"}
    assert str(by_id["o-1"].dt) == "2026-11-29"
    assert str(by_id["o-2"].dt) == "2026-11-30"
    assert all(row.ingested_at is not None for row in rows)


def test_parse_orders_empty_input():
    raw = SPARK.createDataFrame([], RAW_SCHEMA)
    assert parse_orders(raw).count() == 0
