import json
import os
import statistics
import sys
import time

from dotenv import load_dotenv
from pymongo import MongoClient
import redis

# ------------------------------------------------------------
# Configuration
# ------------------------------------------------------------
COLLECTION = "products"        # collection created in HW1
CACHE_TTL_SECONDS = 10         # short TTL so that the demo can wait for it
MEASURED_RUNS = 5              # number of MongoDB and Redis executions per query
RESULTS_FILE = "timing_results.md"

REQUIRED_ENV = ["MONGODB_URI", "MONGODB_DATABASE", "REDIS_HOST", "REDIS_PORT"]
OPTIONAL_ENV = ["REDIS_USERNAME", "REDIS_PASSWORD"]


# ------------------------------------------------------------
# Connections
# ------------------------------------------------------------
def read_config():
    load_dotenv()
    missing = [name for name in REQUIRED_ENV if not os.getenv(name)]
    if missing:
        sys.exit("Missing environment variables: " + ", ".join(missing)
                 + "\nCopy .env.example to .env and fill in the values.")
    config = {name: os.getenv(name) for name in REQUIRED_ENV}
    for name in OPTIONAL_ENV:
        config[name] = os.getenv(name) or None
    return config


def connect(config):
    mongo_client = MongoClient(config["MONGODB_URI"], serverSelectionTimeoutMS=5000)
    mongo_client.admin.command("ping")
    collection = mongo_client[config["MONGODB_DATABASE"]][COLLECTION]

    redis_client = redis.Redis(
        host=config["REDIS_HOST"],
        port=int(config["REDIS_PORT"]),
        username=config["REDIS_USERNAME"],
        password=config["REDIS_PASSWORD"],
        decode_responses=True,
    )
    redis_client.ping()
    return mongo_client, collection, redis_client


# ------------------------------------------------------------
# Generic cache-aside function
# ------------------------------------------------------------
def cached_query(redis_client, cache_key, mongo_query, ttl=CACHE_TTL_SECONDS):
    start = time.perf_counter()
    cached = redis_client.get(cache_key)
    if cached is not None:
        result = json.loads(cached)
        source = "Redis"
    else:
        result = mongo_query()
        redis_client.set(cache_key, json.dumps(result), ex=ttl)
        source = "MongoDB"
    elapsed_ms = (time.perf_counter() - start) * 1000
    return result, source, elapsed_ms


# ------------------------------------------------------------
# Selected queries (from HW1) and their deterministic cache keys
# ------------------------------------------------------------

def build_queries(collection):

    # Every key starts with the database and collection name: the database
    # selected by MONGODB_DATABASE also affects the result, and the prefix keeps
    # our keys apart from other users of a shared Redis server.
    prefix = f"cache:{collection.database.name}:{collection.name}"

    # Q2 – nested-field filter + sort.
    # Why cache: a fixed collection page ("Made in Italy under 2000 CZK") opened
    # by many visitors with the same parameters; prices and brands change
    # rarely, so a result a few minutes old is acceptable.
    def q2(country="Italy", max_price=2000):
        key = f"{prefix}:q2:country={country}:maxPrice={max_price}:sort=price_asc"

        def run():
            cursor = collection.find(
                {"brand.country": country, "price": {"$lt": max_price}}
            ).sort("price", 1)
            return list(cursor)

        return key, run

    # Q4 – range filter + sort + limit + projection.
    # Why cache: the "premium picks" block on the home page; every visitor
    # triggers the same query with the same range and limit and gets the same
    # result. Caching saves sorting the matching products on every page view.
    def q4(min_price=1000, max_price=3000, limit=3):
        key = (f"{prefix}:q4:minPrice={min_price}:maxPrice={max_price}"
               f":sort=price_desc:limit={limit}")

        def run():
            cursor = collection.find(
                {"price": {"$gte": min_price, "$lte": max_price}},
                {"_id": 0, "name": 1, "brand.name": 1, "price": 1},
            ).sort("price", -1).limit(limit)
            return list(cursor)

        return key, run

    # Q7 – aggregation pipeline.
    # Why cache: a statistics view (manager dashboard) opened many times a day.
    # It is the most expensive of the three queries – it groups and sums over
    # the whole collection – and its result changes slowly, so statistics that
    # are a few minutes old are acceptable.
    def q7(min_stock=0):
        key = f"{prefix}:q7:stockGt={min_stock}:groupBy=brand.country:sort=avgPrice_desc"

        def run():
            pipeline = [
                {"$match": {"variants.stock": {"$gt": min_stock}}},
                {"$group": {
                    "_id": "$brand.country",
                    "productCount": {"$sum": 1},
                    "avgPrice": {"$avg": "$price"},
                    "totalStock": {"$sum": {"$sum": "$variants.stock"}},
                }},
                {"$project": {
                    "_id": 0,
                    "country": "$_id",
                    "productCount": 1,
                    "avgPrice": {"$round": ["$avgPrice", 0]},
                    "totalStock": 1,
                }},
                {"$sort": {"avgPrice": -1}},
            ]
            return list(collection.aggregate(pipeline))

        return key, run

    return [
        ("Q2 – Italian brands under 2000 CZK (nested-field filter + sort)", *q2()),
        ("Q4 – Top 3 most expensive products between 1000 and 3000 CZK "
         "(range + sort + limit + projection)", *q4()),
        ("Q7 – Statistics per brand country (aggregation pipeline)", *q7()),
    ]


# ------------------------------------------------------------
# Demonstration sequence
# ------------------------------------------------------------
def print_execution(number, result, source, elapsed_ms):
    print(f"\n  Execution {number}: source = {source}, time = {elapsed_ms:.3f} ms")
    print("  Result:")
    text = json.dumps(result, indent=2, ensure_ascii=False)
    print("\n".join("    " + line for line in text.splitlines()))


def demonstrate(redis_client, title, cache_key, mongo_query):
    print("\n" + "=" * 70)
    print(title)
    print(f"Cache key: {cache_key}   TTL: {CACHE_TTL_SECONDS} s")
    print("=" * 70)

    redis_client.delete(cache_key)  # clean start: the first execution must miss

    for number in (1, 2, 3):
        result, source, elapsed_ms = cached_query(redis_client, cache_key, mongo_query)
        print_execution(number, result, source, elapsed_ms)
        if number == 1:
            print(f"  Stored in Redis, remaining TTL: {redis_client.ttl(cache_key)} s")

    wait = CACHE_TTL_SECONDS + 1
    print(f"\n  Waiting {wait} s until the TTL expires ...")
    time.sleep(wait)
    print(f"  Key exists after waiting: {bool(redis_client.exists(cache_key))}")

    result, source, elapsed_ms = cached_query(redis_client, cache_key, mongo_query)
    print_execution(4, result, source, elapsed_ms)
    print(f"  Stored in Redis again, remaining TTL: {redis_client.ttl(cache_key)} s")


# ------------------------------------------------------------
# Measurements
# ------------------------------------------------------------
def print_measured_run(number, result, source, elapsed_ms):
    # Every measured execution is printed too: source, time and the actual result
    # (on one line, so that the measurement output stays readable).
    print(f"  Run {number}: source = {source}, time = {elapsed_ms:.3f} ms, "
          f"result = {json.dumps(result, ensure_ascii=False)}")


def measure(redis_client, title, cache_key, mongo_query):
    mongo_times, redis_times = [], []
    print(f"{title}\nCache key: {cache_key}")

    # MongoDB executions: the key is deleted before every run, so each run misses
    print(f"\n  {MEASURED_RUNS}x MongoDB (cache miss):")
    for number in range(1, MEASURED_RUNS + 1):
        redis_client.delete(cache_key)
        result, source, elapsed_ms = cached_query(redis_client, cache_key, mongo_query)
        assert source == "MongoDB", "expected a cache miss"
        print_measured_run(number, result, source, elapsed_ms)
        mongo_times.append(elapsed_ms)

    # Redis executions: the last MongoDB run stored the result, so each run hits
    print(f"\n  {MEASURED_RUNS}x Redis (cache hit):")
    for number in range(1, MEASURED_RUNS + 1):
        result, source, elapsed_ms = cached_query(redis_client, cache_key, mongo_query)
        assert source == "Redis", "expected a cache hit"
        print_measured_run(number, result, source, elapsed_ms)
        redis_times.append(elapsed_ms)

    print()
    return mongo_times, redis_times


def results_table(title, mongo_times, redis_times):
    mongo_mean, redis_mean = statistics.mean(mongo_times), statistics.mean(redis_times)
    mongo_median, redis_median = statistics.median(mongo_times), statistics.median(redis_times)

    lines = [f"### {title}", "",
             "| Execution | MongoDB (ms) | Redis (ms) |",
             "|---|---:|---:|"]
    for i, (m, r) in enumerate(zip(mongo_times, redis_times), start=1):
        lines.append(f"| {i} | {m:.3f} | {r:.3f} |")
    lines.append(f"| **Mean** | **{mongo_mean:.3f}** | **{redis_mean:.3f}** |")
    lines.append(f"| **Median** | **{mongo_median:.3f}** | **{redis_median:.3f}** |")
    lines.append("")
    lines.append(f"Comparison: Redis was about {mongo_mean / redis_mean:.1f}x faster "
                 f"by mean and {mongo_median / redis_median:.1f}x faster by median.")
    lines.append("")
    return "\n".join(lines)


# ------------------------------------------------------------
# Main
# ------------------------------------------------------------
def main():
    config = read_config()
    mongo_client, collection, redis_client = connect(config)
    queries = build_queries(collection)

    try:
        for title, cache_key, mongo_query in queries:
            demonstrate(redis_client, title, cache_key, mongo_query)

        print("\n" + "=" * 70)
        print(f"MEASUREMENTS ({MEASURED_RUNS}x MongoDB, {MEASURED_RUNS}x Redis per query)")
        print("=" * 70 + "\n")

        redis_client.ping()
        mongo_client.admin.command("ping")

        tables = []
        for title, cache_key, mongo_query in queries:
            mongo_times, redis_times = measure(redis_client, title, cache_key, mongo_query)
            table = results_table(title, mongo_times, redis_times)
            print(table)
            tables.append(table)

        with open(RESULTS_FILE, "w", encoding="utf-8") as f:
            f.write("# Timing results – Redis cache for MongoDB queries\n\n")
            f.write(f"Measured at {time.strftime('%Y-%m-%d %H:%M:%S')}, "
                    f"{MEASURED_RUNS} MongoDB and {MEASURED_RUNS} Redis executions "
                    f"per query, times in milliseconds (time.perf_counter()).\n\n")
            f.write("\n".join(tables))
        print(f"Results table written to {RESULTS_FILE}")
    finally:
        mongo_client.close()
        redis_client.close()


if __name__ == "__main__":
    main()