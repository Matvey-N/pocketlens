"""Measures NFR-P1, NFR-P3 and NFR-P4 against a running backend. Standard library only.

    BASE=http://localhost:8080/api/v1 python3 perf/measure.py

See perf/README.md for the setup and for what the numbers do and do not show.
"""
import concurrent.futures as futures
import json
import math
import os
import time
import urllib.request
import uuid
from datetime import date, timedelta

BASE = os.environ.get("BASE", "http://localhost:8080/api/v1")
STUB_DELAY = 2 * 1.5  # two model calls per question, see stub_llm.py
MERCHANTS = ["LIDL VILNIUS", "MAXIMA LT", "BOLT RIDE", "SPOTIFY", "NETFLIX.COM", "WOLT ORDER", "CIRCLE K", "RIMI"]


def call(method, path, token=None, body=None, raw=None, content_type="application/json"):
    data = raw if raw is not None else json.dumps(body).encode() if body is not None else None
    headers = {"Content-Type": content_type} if data is not None else {}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(BASE + path, data=data, method=method, headers=headers)
    with urllib.request.urlopen(request, timeout=120) as response:
        text = response.read()
        return json.loads(text) if text else None


def register():
    notice = call("GET", "/privacy-notice")
    return call("POST", "/auth/register", body={
        "email": f"perf-{uuid.uuid4()}@example.com", "password": "Perf12345678", "displayName": "Perf",
        "acceptPrivacyNotice": True, "privacyNoticeVersion": notice["version"]})["accessToken"]


def statement(rows, seed):
    lines = ["Date,Description,Amount,Currency"]
    for i in range(rows):
        day = date(2026, 1, 1) + timedelta(days=i % 360)
        lines.append(f"{day},{MERCHANTS[i % len(MERCHANTS)]},-{1 + i % 90}.{(seed * 7 + i) % 100:02d},EUR")
    return "\n".join(lines).encode()


def upload(token, csv):
    boundary = uuid.uuid4().hex
    raw = (f'--{boundary}\r\nContent-Disposition: form-data; name="format"\r\n\r\ngeneric\r\n'
           f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="s.csv"\r\n'
           f'Content-Type: text/csv\r\n\r\n').encode() + csv + f"\r\n--{boundary}--\r\n".encode()
    return call("POST", "/imports", token, raw=raw, content_type=f"multipart/form-data; boundary={boundary}")


def timed(action):
    start = time.perf_counter()
    result = action()
    return (time.perf_counter() - start), result


def summary(name, seconds, limit):
    if not seconds:
        return False
    ordered = sorted(seconds)
    p95 = ordered[math.ceil(0.95 * len(ordered)) - 1]
    median = ordered[len(ordered) // 2]
    verdict = "met" if p95 <= limit else "NOT MET"
    print(f"| {name} | {len(ordered)} | {median * 1000:.0f} ms | {p95 * 1000:.0f} ms | {limit * 1000:.0f} ms | {verdict} |")
    return p95 <= limit


def main():
    ok = True
    print("| Measurement | Samples | Median | 95th percentile | Limit | Result |\n|---|---|---|---|---|---|")

    def import_once(seed):
        token = register()
        csv = statement(1000, seed)
        seconds, result = timed(lambda: upload(token, csv))
        assert result["imported"] == 1000 and result["categorizedByRules"] == 1000, result
        return seconds

    import_once(0)  # warm-up
    ok &= summary("NFR-P1 import of 1,000 rows, rules only", [import_once(s) for s in range(1, 21)], 5)

    token = register()
    assert upload(token, statement(10000, 1))["imported"] == 10000
    call("GET", "/dashboard?month=2026-06", token)
    ok &= summary("NFR-P3 dashboard, 10,000 transactions, cache disabled",
                  [timed(lambda m=1 + i % 12: call("GET", f"/dashboard?month=2026-{m:02d}", token))[0]
                   for i in range(100)], 0.5)

    def ask(user):
        try:
            seconds, result = timed(lambda: call("POST", f"/conversations/{user[1]}/messages", user[0],
                                                 {"content": "Where does my money go this year?"}))
            return seconds, result["answer"]["sourceTransactionCount"] > 0
        except Exception as error:  # noqa: BLE001 - every failure counts as an error of the load test
            print("error:", error)
            return 0.0, False

    def user():
        t = register()
        upload(t, statement(1000, 1))
        return t, call("POST", "/conversations", t)["id"]

    people = [user() for _ in range(50)]
    for count in (10, 50):
        with futures.ThreadPoolExecutor(count) as pool:
            results = list(pool.map(ask, people[:count] * 5))
        errors = sum(not success for _, success in results)
        print(f"{count} concurrent users: {len(results)} questions, {errors} errors", flush=True)
        ok &= errors == 0
        ok &= summary(f"NFR-P4 answer with {count} concurrent users minus {STUB_DELAY:.0f} s of simulated model time",
                [max(0.0, s - STUB_DELAY) for s, success in results if success], 7)
    raise SystemExit(0 if ok else 1)


if __name__ == "__main__":
    main()
