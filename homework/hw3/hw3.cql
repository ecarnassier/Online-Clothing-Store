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

USE f26_sultaest;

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
-- ============================================================
-- Test data: 31 events, each written to BOTH tables in one logged batch
-- ============================================================
-- Products: p01 Basic Tee (499, sale 399), p02 (899), p05 Slim Fit Jeans (1290, sale 990),
--           p09 Urban Sneaker (2490, sale 1990)
-- Visitors: cust-03, cust-07, cust-12, cust-21 (registered); guest-a81f, guest-3c9d, guest-f27e (guests)
-- Queried period: November 2026. Events in October and December lie outside it.
--   p01: 3 Oct + 8 Nov + 1 Dec  -> Q1 LIMIT 5 cuts 8 November rows to 5
--   cust-07: 3 Oct + 8 Nov + 2 Dec -> Q3 returns only the 8 November rows
--   p01 / p05 / p09: 12 / 8 / 7 events -> Q4 PER PARTITION LIMIT 3 cuts each to 3
-- Note: p03 is intentionally NOT used, it is reserved for the TTL demonstration.

-- October: outside the Q1/Q2/Q3 range
BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p01', '2026-10-08 09:15:00+0000', f38b2ffc-80a4-4f5a-91c9-bc701e7ea419, 'cust-07', 'view', 0, 499);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-07', '2026-10-08 09:15:00+0000', f38b2ffc-80a4-4f5a-91c9-bc701e7ea419, 'p01', 'view', 0, 499);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p01', '2026-10-08 09:18:00+0000', f3f49249-dc28-4f90-a5ae-c7978306d03b, 'cust-07', 'add_to_cart', 1, 499);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-07', '2026-10-08 09:18:00+0000', f3f49249-dc28-4f90-a5ae-c7978306d03b, 'p01', 'add_to_cart', 1, 499);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p05', '2026-10-15 12:05:00+0000', e5121482-3929-4d22-a255-accb1a466884, 'cust-12', 'purchase', 1, 1290);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-12', '2026-10-15 12:05:00+0000', e5121482-3929-4d22-a255-accb1a466884, 'p05', 'purchase', 1, 1290);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p01', '2026-10-21 17:40:00+0000', 6bad6be2-8e7a-46e9-9f19-950499dd251d, 'guest-a81f', 'view', 0, 499);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('guest-a81f', '2026-10-21 17:40:00+0000', 6bad6be2-8e7a-46e9-9f19-950499dd251d, 'p01', 'view', 0, 499);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p09', '2026-10-29 20:10:00+0000', d7a7a3cc-8c3d-4f16-9293-de8fc88b2875, 'cust-07', 'view', 0, 2490);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-07', '2026-10-29 20:10:00+0000', d7a7a3cc-8c3d-4f16-9293-de8fc88b2875, 'p09', 'view', 0, 2490);
APPLY BATCH;

-- November: inside the queried range
BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p01', '2026-11-02 10:30:00+0000', 7dabe929-c4a3-44bf-86cd-75e9bb049a79, 'cust-12', 'view', 0, 499);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-12', '2026-11-02 10:30:00+0000', 7dabe929-c4a3-44bf-86cd-75e9bb049a79, 'p01', 'view', 0, 499);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p05', '2026-11-03 13:00:00+0000', 70eb9a0a-9626-4ae6-85e8-18fac0433cbd, 'cust-03', 'view', 0, 1290);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-03', '2026-11-03 13:00:00+0000', 70eb9a0a-9626-4ae6-85e8-18fac0433cbd, 'p05', 'view', 0, 1290);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p05', '2026-11-03 13:06:00+0000', 14aa4e71-9d3c-4dec-80a6-1f933d6c51e3, 'cust-03', 'add_to_cart', 1, 1290);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-03', '2026-11-03 13:06:00+0000', 14aa4e71-9d3c-4dec-80a6-1f933d6c51e3, 'p05', 'add_to_cart', 1, 1290);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p01', '2026-11-05 14:12:00+0000', 1919e93a-d117-45ad-8988-93101c593af5, 'cust-07', 'add_to_cart', 2, 499);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-07', '2026-11-05 14:12:00+0000', 1919e93a-d117-45ad-8988-93101c593af5, 'p01', 'add_to_cart', 2, 499);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p01', '2026-11-05 14:20:00+0000', e4163207-d094-4996-82f0-ee99731c9452, 'cust-07', 'purchase', 2, 499);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-07', '2026-11-05 14:20:00+0000', e4163207-d094-4996-82f0-ee99731c9452, 'p01', 'purchase', 2, 499);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p09', '2026-11-06 18:30:00+0000', 5071950e-adec-4f11-bd83-6e77af67d461, 'cust-21', 'view', 0, 2490);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-21', '2026-11-06 18:30:00+0000', 5071950e-adec-4f11-bd83-6e77af67d461, 'p09', 'view', 0, 2490);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p05', '2026-11-09 16:20:00+0000', 59001ac9-4063-49bc-a5b0-0a2d35d14880, 'cust-07', 'view', 0, 1290);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-07', '2026-11-09 16:20:00+0000', 59001ac9-4063-49bc-a5b0-0a2d35d14880, 'p05', 'view', 0, 1290);
APPLY BATCH;

-- same event_time as the next p01 event -> both rows kept thanks to event_id in the key
BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p01', '2026-11-11 19:45:00+0000', 5b4c8012-ede7-4d0c-bfb8-8309fadb8908, 'guest-3c9d', 'view', 0, 499);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('guest-3c9d', '2026-11-11 19:45:00+0000', 5b4c8012-ede7-4d0c-bfb8-8309fadb8908, 'p01', 'view', 0, 499);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p01', '2026-11-11 19:45:00+0000', bef7e268-ffe9-46ab-a058-1ccace1d62e0, 'cust-21', 'view', 0, 499);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-21', '2026-11-11 19:45:00+0000', bef7e268-ffe9-46ab-a058-1ccace1d62e0, 'p01', 'view', 0, 499);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p09', '2026-11-14 11:11:00+0000', b91dddd9-1389-4372-a341-738c837a7935, 'cust-07', 'add_to_cart', 1, 2490);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-07', '2026-11-14 11:11:00+0000', b91dddd9-1389-4372-a341-738c837a7935, 'p09', 'add_to_cart', 1, 2490);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p09', '2026-11-14 11:25:00+0000', 89be9c1c-8eb5-440f-96f4-488157241955, 'cust-07', 'purchase', 1, 2490);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-07', '2026-11-14 11:25:00+0000', 89be9c1c-8eb5-440f-96f4-488157241955, 'p09', 'purchase', 1, 2490);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p01', '2026-11-18 08:55:00+0000', 24114258-751b-4c83-89a0-47dc4ac87fc0, 'cust-07', 'return', 1, 499);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-07', '2026-11-18 08:55:00+0000', 24114258-751b-4c83-89a0-47dc4ac87fc0, 'p01', 'return', 1, 499);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p02', '2026-11-20 12:00:00+0000', b766ff10-b437-4db5-a511-49bbe060a724, 'cust-07', 'view', 0, 899);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-07', '2026-11-20 12:00:00+0000', b766ff10-b437-4db5-a511-49bbe060a724, 'p02', 'view', 0, 899);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p02', '2026-11-20 12:04:00+0000', d9090b89-0655-4096-8f1a-8a1d93d20470, 'cust-07', 'add_to_cart', 1, 899);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-07', '2026-11-20 12:04:00+0000', d9090b89-0655-4096-8f1a-8a1d93d20470, 'p02', 'add_to_cart', 1, 899);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p02', '2026-11-24 17:30:00+0000', 7608d942-5d11-4a9d-9e6c-9992b5fb12e0, 'guest-f27e', 'view', 0, 899);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('guest-f27e', '2026-11-24 17:30:00+0000', 7608d942-5d11-4a9d-9e6c-9992b5fb12e0, 'p02', 'view', 0, 899);
APPLY BATCH;

-- Black Friday sale prices
BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p01', '2026-11-27 21:03:00+0000', e41686cd-6616-4227-9737-14726c167229, 'guest-f27e', 'add_to_cart', 3, 399);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('guest-f27e', '2026-11-27 21:03:00+0000', e41686cd-6616-4227-9737-14726c167229, 'p01', 'add_to_cart', 3, 399);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p01', '2026-11-27 21:07:00+0000', de0279e1-7f9a-4098-8df0-5f2595f19a51, 'guest-f27e', 'purchase', 3, 399);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('guest-f27e', '2026-11-27 21:07:00+0000', de0279e1-7f9a-4098-8df0-5f2595f19a51, 'p01', 'purchase', 3, 399);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p05', '2026-11-27 22:15:00+0000', cd73de00-81a0-4a05-ace9-da661dcf884c, 'cust-12', 'purchase', 1, 990);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-12', '2026-11-27 22:15:00+0000', cd73de00-81a0-4a05-ace9-da661dcf884c, 'p05', 'purchase', 1, 990);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p09', '2026-11-28 09:00:00+0000', e01c683e-99a4-4df0-9de3-a361c0099eba, 'guest-3c9d', 'view', 0, 1990);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('guest-3c9d', '2026-11-28 09:00:00+0000', e01c683e-99a4-4df0-9de3-a361c0099eba, 'p09', 'view', 0, 1990);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p05', '2026-11-28 10:40:00+0000', 864fa3f3-eab0-4e9b-a5ed-0de47db4304d, 'guest-a81f', 'view', 0, 990);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('guest-a81f', '2026-11-28 10:40:00+0000', 864fa3f3-eab0-4e9b-a5ed-0de47db4304d, 'p05', 'view', 0, 990);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p09', '2026-11-29 15:45:00+0000', 90624fe3-6b82-46c9-982f-b0f1423674a6, 'cust-03', 'purchase', 1, 1990);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-03', '2026-11-29 15:45:00+0000', 90624fe3-6b82-46c9-982f-b0f1423674a6, 'p09', 'purchase', 1, 1990);
APPLY BATCH;

-- December: outside the range again (newest events, visible in Q4)
BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p01', '2026-12-02 10:15:00+0000', 8350a73f-7aac-419f-bb75-9e0fed1d9d16, 'cust-07', 'view', 0, 499);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-07', '2026-12-02 10:15:00+0000', 8350a73f-7aac-419f-bb75-9e0fed1d9d16, 'p01', 'view', 0, 499);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p05', '2026-12-04 19:20:00+0000', 93550840-067f-4cfc-8e1f-d3d9849acfb5, 'cust-07', 'purchase', 1, 1290);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-07', '2026-12-04 19:20:00+0000', 93550840-067f-4cfc-8e1f-d3d9849acfb5, 'p05', 'purchase', 1, 1290);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p05', '2026-12-06 14:00:00+0000', d1711cbd-2106-419e-840d-31b5397a7623, 'guest-a81f', 'purchase', 1, 1290);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('guest-a81f', '2026-12-06 14:00:00+0000', d1711cbd-2106-419e-840d-31b5397a7623, 'p05', 'purchase', 1, 1290);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p09', '2026-12-08 20:30:00+0000', 85f184e0-b464-4554-b675-299b0c83e786, 'cust-21', 'view', 0, 2490);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-21', '2026-12-08 20:30:00+0000', 85f184e0-b464-4554-b675-299b0c83e786, 'p09', 'view', 0, 2490);
APPLY BATCH;

BEGIN BATCH
INSERT INTO events_by_product (product_id, event_time, event_id, visitor_id, event_type, quantity, price)
VALUES ('p02', '2026-12-10 09:45:00+0000', b7a1774f-1a42-421e-aba4-c70ee306f0c4, 'cust-12', 'purchase', 1, 899);
INSERT INTO events_by_visitor (visitor_id, event_time, event_id, product_id, event_type, quantity, price)
VALUES ('cust-12', '2026-12-10 09:45:00+0000', b7a1774f-1a42-421e-aba4-c70ee306f0c4, 'p02', 'purchase', 1, 899);
APPLY BATCH;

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
