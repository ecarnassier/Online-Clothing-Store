-- ============================================================
-- HW3 – Cassandra – Online Clothing Store
-- Product interaction events (append-heavy event history)
-- ============================================================

-- ------------------------------------------------------------
-- Data description
-- ------------------------------------------------------------
-- Domain: the same online clothing store as in HW1. product_id values are the
-- product _id values from HW1 (MongoDB collection "products"), e.g. p01 Basic Tee,
-- p05 Slim Fit Jeans, p09 Urban Sneaker.
--
-- Event = one interaction of a visitor with a product on the website.
-- Events are only appended, never updated.
--
-- Event structure:
--   event_id    uuid       unique identifier of the event
--   product_id  text       product the event is about (HW1 product _id)
--   visitor_id  text       who triggered the event: account id for registered
--                          customers (e.g. cust-07), session id for guests
--                          (e.g. guest-a81f), so it is never null
--   event_time  timestamp  when the event happened (UTC)
--   event_type  text       view | add_to_cart | purchase | return
--   quantity    int        number of items (0 for views)
--   price       decimal    unit price in CZK at the time of the event
--
-- Expected write rate (estimate for a small e-shop):
--   ~1,000 visitors/day x ~10 interactions each = ~10,000 events/day
--   (~0.1 events/s on average); peak hour during a sale ~10x more,
--   i.e. ~4,000 events/hour (~1 event/s).
--
-- Retention period: 1 year (older events are not needed for analytics).
--   Implemented with default_time_to_live = 31536000 s on both tables,
--   so old events are removed automatically.
--   With this rate one product collects at most tens of thousands of events
--   per year, so a partition per product stays small enough; no time bucketing
--   of the partition key is needed.

//TODO CHECK KEYSPACE ON SCHOOL SERVER

DROP TABLE IF EXISTS events_by_product;
DROP TABLE IF EXISTS events_by_visitor;

-- ------------------------------------------------------------
-- Table 1: events_by_product  – supports Q1, Q2, Q4
-- ------------------------------------------------------------
-- PRIMARY KEY ((product_id), event_time, event_id)
--   Partition key: product_id – Q1, Q2 and Q4 all ask about specific products,
--     so all events of one product are stored in one partition and each query
--     reads only the partition(s) it needs.
--   Clustering columns: event_time, event_id
--     event_time – allows time-range restrictions inside the partition.
--     event_id   – makes the key unique, so two events with the same timestamp
--                  do not overwrite each other.
--   CLUSTERING ORDER BY (event_time DESC) – newest events first, so
--     "latest N" is just LIMIT N / PER PARTITION LIMIT N without sorting.
CREATE TABLE events_by_product (
                                   product_id  text,
                                   event_time  timestamp,
                                   event_id    uuid,
                                   visitor_id  text,
                                   event_type  text,
                                   quantity    int,
                                   price       decimal,
                                   PRIMARY KEY ((product_id), event_time, event_id)
) WITH CLUSTERING ORDER BY (event_time DESC, event_id ASC)
   AND default_time_to_live = 31536000;

-- ------------------------------------------------------------
-- Table 2: events_by_visitor  – supports Q3
-- ------------------------------------------------------------
-- PRIMARY KEY ((visitor_id), event_time, event_id)
--   Partition key: visitor_id – Q3 asks about one visitor. In table 1 a visitor's
--     events are spread over the partitions of all products, so the query would
--     need ALLOW FILTERING there. This table stores the same events partitioned
--     by visitor (denormalization).
--   Clustering columns and order: same reasoning as in table 1.
--
-- Every event is written to BOTH tables with the same event_id,
-- in one logged batch (BEGIN BATCH ... APPLY BATCH), so the tables stay consistent.
CREATE TABLE events_by_visitor (
                                   visitor_id  text,
                                   event_time  timestamp,
                                   event_id    uuid,
                                   product_id  text,
                                   event_type  text,
                                   quantity    int,
                                   price       decimal,
                                   PRIMARY KEY ((visitor_id), event_time, event_id)
) WITH CLUSTERING ORDER BY (event_time DESC, event_id ASC)
   AND default_time_to_live = 31536000;

-- ============================================================
-- Test data (at least 30 events)
-- ============================================================
-- TODO (team): insert the test events here. Requirements:
--   * at least 30 events, each with a unique event_id
--   * every event written to BOTH tables in one batch with the SAME event_id
--     (write the uuid literally; uuid() would generate two different ids):
--       BEGIN BATCH
--         INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
--         VALUES ('p01', '2026-11-05 14:20:00+0000', 14cd83b4-ea41-505f-bc29-2800cb45c114, 'cust-07', 'purchase', 1, 499);
--         INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
--         VALUES ('cust-07', '2026-11-05 14:20:00+0000', 14cd83b4-ea41-505f-bc29-2800cb45c114, 'p01', 'purchase', 1, 499);
--       APPLY BATCH;
--   * Q1/Q2: p01 has MORE than 5 events in November 2026 and some events
--     outside November (e.g. October)
--   * Q3: cust-07 has several events in November 2026 and some outside November
--   * Q4: p01, p05 and p09 each have MORE than 3 events
--   * a few guests (guest-...) and several registered customers (cust-...)
--   * optionally two events of p01 with the same event_time (shows why event_id
--     is part of the key)

-- ============================================================
-- QUERIES
-- ============================================================

-- ------------------------------------------------------------
-- Q1 – Latest N events for an entity within a bounded period
-- Table 1. product_id = 'p01' restricts the query to one partition
-- (all events of Basic Tee). The event_time range slices that partition,
-- which is allowed because event_time is the first clustering column.
-- Events are stored newest-first, so LIMIT 5 returns the 5 latest events.
-- Expected: 5 November events of p01, newest first; October events excluded.
-- ------------------------------------------------------------
SELECT event_time, event_type, visitor_id, quantity, price
FROM events_by_product
WHERE product_id = 'p01'
  AND event_time >= '2026-11-01 00:00:00+0000' AND event_time < '2026-12-01 00:00:00+0000'
LIMIT 5;

-- ------------------------------------------------------------
-- Q2 – Aggregate statistics for an entity within a time range
-- Table 1. Same partition and time range as Q1, aggregated:
--   COUNT(*) – number of events, SUM(quantity) – number of items involved,
--   MIN/MAX(price) – price range in the period.
-- The aggregation runs inside one partition.
-- Expected: one row; only November events of p01 are counted.
-- ------------------------------------------------------------
SELECT COUNT(*) AS events, SUM(quantity) AS units,
       MIN(price) AS min_price, MAX(price) AS max_price
FROM events_by_product
WHERE product_id = 'p01'
  AND event_time >= '2026-11-01 00:00:00+0000' AND event_time < '2026-12-01 00:00:00+0000';

-- ------------------------------------------------------------
-- Q3 – Events accessed by a different entity (visitor)
-- Table 2. All events of one visitor are read from a single partition;
-- in table 1 this would require ALLOW FILTERING.
-- Expected: cust-07's November events across several products;
-- events outside November excluded.
-- ------------------------------------------------------------
SELECT event_time, product_id, event_type, quantity, price
FROM events_by_visitor
WHERE visitor_id = 'cust-07'
  AND event_time >= '2026-11-01 00:00:00+0000' AND event_time < '2026-12-01 00:00:00+0000';

-- ------------------------------------------------------------
-- Q4 – Latest N events for each of several entities, using IN
-- Table 1. IN on the partition key reads several partitions
-- (p01 Basic Tee, p05 Slim Fit Jeans, p09 Urban Sneaker).
-- PER PARTITION LIMIT 3 returns the 3 newest events from EACH partition
-- (a plain LIMIT 3 would return only 3 rows in total).
-- No ORDER BY is needed: each partition is already sorted newest-first.
-- Expected: 3 rows for each of the three products.
-- ------------------------------------------------------------
SELECT product_id, event_time, event_type, visitor_id
FROM events_by_product
WHERE product_id IN ('p01', 'p05', 'p09')
    PER PARTITION LIMIT 3;

-- ============================================================
-- TTL demonstration
-- ============================================================
-- 1) Rows inserted without USING TTL get the table default (1 year).
--    TTL() shows the remaining seconds of a regular (non-key) column;
--    the value is close to 31536000.
SELECT event_time, event_type, TTL(event_type) AS ttl_seconds
FROM events_by_product
WHERE product_id = 'p01'
LIMIT 3;

-- 2) An event inserted with an explicit short TTL (60 s) overrides the default.
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p03', '2026-12-13 12:00:00+0000', 0c1f6c2e-8a51-4c8e-9a3d-6f1b2e7d9a01, 'guest-ttl1', 'view', 0, 1190)
    USING TTL 60;

-- Right after the insert: the row exists and ttl_seconds is at most 60.
SELECT event_time, event_type, TTL(event_type) AS ttl_seconds
FROM events_by_product
WHERE product_id = 'p03';

-- Run this SELECT again after more than 60 seconds:
-- the result is empty, the event expired and was removed automatically.
