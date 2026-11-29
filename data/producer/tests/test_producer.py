import json
from datetime import datetime, timezone

from producer import generate_orders, make_order


def test_order_has_expected_schema():
    order = make_order("run-1", 0, now=datetime(2026, 11, 29, 12, 0, 0, tzinfo=timezone.utc))
    assert set(order) == {
        "order_id",
        "customer_id",
        "product_id",
        "quantity",
        "unit_price",
        "currency",
        "status",
        "event_time",
        "run_id",
        "source",
    }
    assert order["event_time"] == "2026-11-29T12:00:00Z"
    assert order["run_id"] == "run-1"
    assert order["source"] == "streamforge-producer"
    assert 1 <= order["quantity"] <= 5
    assert 5.0 <= order["unit_price"] <= 500.0
    assert order["currency"] in {"EUR", "USD", "GBP"}
    assert order["status"] in {"created", "paid", "shipped"}
    json.dumps(order)


def test_order_ids_are_deterministic_for_same_run_and_index():
    now = datetime(2026, 11, 29, tzinfo=timezone.utc)
    first = make_order("run-42", 7, now=now)
    second = make_order("run-42", 7, now=now)
    assert first == second


def test_order_ids_differ_across_runs():
    now = datetime(2026, 11, 29, tzinfo=timezone.utc)
    first = make_order("run-a", 0, now=now)
    second = make_order("run-b", 0, now=now)
    assert first["order_id"] != second["order_id"]


def test_generate_orders_count_and_unique_ids():
    orders = list(generate_orders("run-9", 50))
    assert len(orders) == 50
    assert len({order["order_id"] for order in orders}) == 50
