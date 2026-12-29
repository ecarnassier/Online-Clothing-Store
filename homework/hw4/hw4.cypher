// ============================================================
// HW4 - Neo4j - Online Clothing Store
// Customers, purchases, reviews, referrals, outfit pairs and the category tree
// ============================================================
//
// Why this part of the domain is a graph
// --------------------------------------
// The questions the shop asks here are about connections, not about single records:
//   - "customers who bought what you bought also bought ..." - a chain
//     customer -> product <- other customer -> product,
//   - "which items does a stylist pair with this one" and "who bought a complete outfit",
//   - "who brought this customer to the shop" - a referral chain of any length,
//   - sales of a category including all its subcategories - a tree of any depth.
// In a relational or document model every hop of such a chain is another join or
// lookup, and the number of hops (referral depth, category depth) is not known in
// advance. In a graph the relationships are stored directly and a query just
// follows them, including variable-length paths (*), so these questions map
// one-to-one onto Cypher patterns.
//
// Data model
// ----------
// Nodes (32):
//   (:Customer {id, name, city, registered})   8  - ids as in HW3 (cust-03, cust-07, ...)
//   (:Product  {id, name, price})             12  - ids, names, list prices from HW1
//   (:Brand    {name, country})                5  - brands from HW1
//   (:Category {name})                         7  - Catalog > Clothing/Footwear > leaf categories
// Relationships (77):
//   (:Customer)-[:BOUGHT {date, quantity, price}]->(:Product)   23  price = unit price paid
//   (:Customer)-[:REVIEWED {rating, date}]->(:Product)          10  rating 1-5
//   (:Customer)-[:REFERRED {date}]->(:Customer)                  6  referral programme
//   (:Product)-[:PAIRS_WITH]->(:Product)                         8  stylist outfit pairs
//   (:Product)-[:MADE_BY]->(:Brand)                             12
//   (:Product)-[:IN_CATEGORY]->(:Category)                      12  always a leaf category
//   (:Category)-[:SUBCATEGORY_OF]->(:Category)                   6
// Relationship properties are used only where they belong to the relationship
// itself: when and for how much something was bought, the rating of a review,
// the date of a referral. PAIRS_WITH has no natural property, so it has none.
//
// Run: cypher-shell -u <user> -p <password> -f hw4.cypher

// ------------------------------------------------------------
// Clean start: remove only the nodes of this homework
// ------------------------------------------------------------
MATCH (n)
WHERE n:Customer OR n:Product OR n:Brand OR n:Category
DETACH DELETE n;

// Unique ids / names (also index the lookups used below)
CREATE CONSTRAINT customer_id IF NOT EXISTS FOR (c:Customer) REQUIRE c.id IS UNIQUE;
CREATE CONSTRAINT product_id IF NOT EXISTS FOR (p:Product) REQUIRE p.id IS UNIQUE;
CREATE CONSTRAINT brand_name IF NOT EXISTS FOR (b:Brand) REQUIRE b.name IS UNIQUE;
CREATE CONSTRAINT category_name IF NOT EXISTS FOR (c:Category) REQUIRE c.name IS UNIQUE;

// ============================================================
// Test data
// ============================================================
// Designed so that every query has a clear, checkable result:
//   - referral tree: Jana -> Petr -> Eva -> Jakub (3 hops), Jana -> Lucie -> Klara,
//     Petr -> Martin, Tomas came without a referral,
//   - 8 outfit pairs, 6 of them bought complete by somebody, 2 by nobody,
//   - Petr (cust-07) shares purchases with 5 customers but not with Martin and Jakub,
//   - 3 of the 10 reviews come from customers who never bought the product.

// Brands (5)
UNWIND [
  {name: 'Nordwear', country: 'Sweden'},
  {name: 'Urbanfox', country: 'Czech Republic'},
  {name: 'Denimo', country: 'Italy'},
  {name: 'Pacific Thread', country: 'USA'},
  {name: 'Stepline', country: 'Italy'}
] AS row
CREATE (:Brand {name: row.name, country: row.country});

// Categories (7)
UNWIND [
  {name: 'Catalog'},
  {name: 'Clothing'},
  {name: 'Footwear'},
  {name: 'T-Shirts'},
  {name: 'Jeans'},
  {name: 'Sneakers'},
  {name: 'Boots'}
] AS row
CREATE (:Category {name: row.name});

// Products (12) - ids, names, list prices from HW1
UNWIND [
  {id: 'p01', name: 'Basic Tee', price: 499},
  {id: 'p02', name: 'Oversized Tee', price: 699},
  {id: 'p03', name: 'Linen Tee', price: 1190},
  {id: 'p05', name: 'Slim Fit Jeans', price: 1490},
  {id: 'p06', name: 'Regular Jeans', price: 790},
  {id: 'p07', name: 'Skinny Black Jeans', price: 1690},
  {id: 'p08', name: 'Relaxed Jeans', price: 2390},
  {id: 'p09', name: 'Urban Sneaker', price: 2490},
  {id: 'p10', name: 'Leather Boot', price: 3990},
  {id: 'p11', name: 'Canvas Sneaker', price: 1290},
  {id: 'p12', name: 'Running Shoe', price: 2890},
  {id: 'p15', name: 'Chelsea Boot', price: 3490}
] AS row
CREATE (:Product {id: row.id, name: row.name, price: row.price});

// Customers (8) - ids as in HW3
UNWIND [
  {id: 'cust-03', name: 'Jana Novakova', city: 'Praha', registered: '2026-08-01'},
  {id: 'cust-07', name: 'Petr Svoboda', city: 'Praha', registered: '2026-08-20'},
  {id: 'cust-05', name: 'Lucie Prochazkova', city: 'Brno', registered: '2026-08-25'},
  {id: 'cust-12', name: 'Eva Dvorakova', city: 'Praha', registered: '2026-09-05'},
  {id: 'cust-09', name: 'Martin Kucera', city: 'Ostrava', registered: '2026-09-12'},
  {id: 'cust-14', name: 'Klara Vesela', city: 'Brno', registered: '2026-09-20'},
  {id: 'cust-21', name: 'Tomas Cerny', city: 'Plzen', registered: '2026-09-24'},
  {id: 'cust-18', name: 'Jakub Horak', city: 'Praha', registered: '2026-10-01'}
] AS row
CREATE (:Customer {id: row.id, name: row.name, city: row.city, registered: date(row.registered)});

// Category hierarchy (6 x SUBCATEGORY_OF)
UNWIND [
  {child: 'Clothing', parent: 'Catalog'},
  {child: 'Footwear', parent: 'Catalog'},
  {child: 'T-Shirts', parent: 'Clothing'},
  {child: 'Jeans', parent: 'Clothing'},
  {child: 'Sneakers', parent: 'Footwear'},
  {child: 'Boots', parent: 'Footwear'}
] AS row
MATCH (child:Category {name: row.child}), (parent:Category {name: row.parent})
CREATE (child)-[:SUBCATEGORY_OF]->(parent);

// Product -> leaf category (12 x IN_CATEGORY)
UNWIND [
  {product: 'p01', category: 'T-Shirts'},
  {product: 'p02', category: 'T-Shirts'},
  {product: 'p03', category: 'T-Shirts'},
  {product: 'p05', category: 'Jeans'},
  {product: 'p06', category: 'Jeans'},
  {product: 'p07', category: 'Jeans'},
  {product: 'p08', category: 'Jeans'},
  {product: 'p09', category: 'Sneakers'},
  {product: 'p10', category: 'Boots'},
  {product: 'p11', category: 'Sneakers'},
  {product: 'p12', category: 'Sneakers'},
  {product: 'p15', category: 'Boots'}
] AS row
MATCH (p:Product {id: row.product}), (c:Category {name: row.category})
CREATE (p)-[:IN_CATEGORY]->(c);

// Product -> brand (12 x MADE_BY)
UNWIND [
  {product: 'p01', brand: 'Nordwear'},
  {product: 'p02', brand: 'Urbanfox'},
  {product: 'p03', brand: 'Denimo'},
  {product: 'p05', brand: 'Denimo'},
  {product: 'p06', brand: 'Pacific Thread'},
  {product: 'p07', brand: 'Urbanfox'},
  {product: 'p08', brand: 'Denimo'},
  {product: 'p09', brand: 'Stepline'},
  {product: 'p10', brand: 'Stepline'},
  {product: 'p11', brand: 'Pacific Thread'},
  {product: 'p12', brand: 'Nordwear'},
  {product: 'p15', brand: 'Nordwear'}
] AS row
MATCH (p:Product {id: row.product}), (b:Brand {name: row.brand})
CREATE (p)-[:MADE_BY]->(b);

// Stylist outfit pairs (8 x PAIRS_WITH), stored once, the meaning is symmetric
UNWIND [
  {a: 'p01', b: 'p05'},
  {a: 'p01', b: 'p11'},
  {a: 'p02', b: 'p08'},
  {a: 'p02', b: 'p09'},
  {a: 'p03', b: 'p06'},
  {a: 'p05', b: 'p09'},
  {a: 'p07', b: 'p15'},
  {a: 'p08', b: 'p12'}
] AS row
MATCH (a:Product {id: row.a}), (b:Product {id: row.b})
CREATE (a)-[:PAIRS_WITH]->(b);

// Referral programme (6 x REFERRED), date = when the new customer registered
UNWIND [
  {referrer: 'cust-03', newCustomer: 'cust-07', date: '2026-08-20'},
  {referrer: 'cust-03', newCustomer: 'cust-05', date: '2026-08-25'},
  {referrer: 'cust-07', newCustomer: 'cust-12', date: '2026-09-05'},
  {referrer: 'cust-07', newCustomer: 'cust-09', date: '2026-09-12'},
  {referrer: 'cust-05', newCustomer: 'cust-14', date: '2026-09-20'},
  {referrer: 'cust-12', newCustomer: 'cust-18', date: '2026-10-01'}
] AS row
MATCH (r:Customer {id: row.referrer}), (n:Customer {id: row.newCustomer})
CREATE (r)-[:REFERRED {date: date(row.date)}]->(n);

// Purchases (23 x BOUGHT), price = unit price actually paid (Black Friday prices on 2026-11-27)
UNWIND [
  {customer: 'cust-03', product: 'p01', date: '2026-08-10', quantity: 2, price: 499},
  {customer: 'cust-03', product: 'p05', date: '2026-08-10', quantity: 1, price: 1490},
  {customer: 'cust-03', product: 'p15', date: '2026-10-12', quantity: 1, price: 3490},
  {customer: 'cust-07', product: 'p01', date: '2026-08-28', quantity: 1, price: 499},
  {customer: 'cust-07', product: 'p09', date: '2026-09-18', quantity: 1, price: 2490},
  {customer: 'cust-05', product: 'p01', date: '2026-09-01', quantity: 1, price: 499},
  {customer: 'cust-05', product: 'p05', date: '2026-09-01', quantity: 1, price: 1490},
  {customer: 'cust-05', product: 'p11', date: '2026-09-14', quantity: 1, price: 1290},
  {customer: 'cust-12', product: 'p02', date: '2026-09-08', quantity: 2, price: 699},
  {customer: 'cust-12', product: 'p09', date: '2026-09-08', quantity: 1, price: 2490},
  {customer: 'cust-12', product: 'p08', date: '2026-10-05', quantity: 1, price: 2390},
  {customer: 'cust-21', product: 'p09', date: '2026-09-25', quantity: 1, price: 2490},
  {customer: 'cust-21', product: 'p02', date: '2026-10-02', quantity: 1, price: 699},
  {customer: 'cust-21', product: 'p12', date: '2026-11-27', quantity: 1, price: 2290},
  {customer: 'cust-14', product: 'p03', date: '2026-10-10', quantity: 1, price: 1190},
  {customer: 'cust-14', product: 'p01', date: '2026-11-27', quantity: 2, price: 399},
  {customer: 'cust-14', product: 'p05', date: '2026-11-27', quantity: 1, price: 990},
  {customer: 'cust-09', product: 'p07', date: '2026-09-15', quantity: 1, price: 1690},
  {customer: 'cust-09', product: 'p06', date: '2026-10-20', quantity: 2, price: 790},
  {customer: 'cust-09', product: 'p15', date: '2026-11-03', quantity: 1, price: 3490},
  {customer: 'cust-18', product: 'p03', date: '2026-10-03', quantity: 1, price: 1190},
  {customer: 'cust-18', product: 'p06', date: '2026-10-03', quantity: 1, price: 790},
  {customer: 'cust-18', product: 'p10', date: '2026-11-12', quantity: 1, price: 3990}
] AS row
MATCH (c:Customer {id: row.customer}), (p:Product {id: row.product})
CREATE (c)-[:BOUGHT {date: date(row.date), quantity: row.quantity, price: row.price}]->(p);

// Reviews (10 x REVIEWED), some reviewers never bought the product
UNWIND [
  {customer: 'cust-03', product: 'p01', rating: 5, date: '2026-08-20'},
  {customer: 'cust-05', product: 'p01', rating: 4, date: '2026-09-10'},
  {customer: 'cust-21', product: 'p01', rating: 1, date: '2026-10-15'},
  {customer: 'cust-07', product: 'p09', rating: 5, date: '2026-09-30'},
  {customer: 'cust-12', product: 'p09', rating: 4, date: '2026-09-20'},
  {customer: 'cust-14', product: 'p05', rating: 4, date: '2026-12-02'},
  {customer: 'cust-09', product: 'p05', rating: 1, date: '2026-10-25'},
  {customer: 'cust-09', product: 'p15', rating: 5, date: '2026-11-10'},
  {customer: 'cust-18', product: 'p15', rating: 2, date: '2026-11-20'},
  {customer: 'cust-18', product: 'p06', rating: 4, date: '2026-10-15'}
] AS row
MATCH (c:Customer {id: row.customer}), (p:Product {id: row.product})
CREATE (c)-[:REVIEWED {rating: row.rating, date: date(row.date)}]->(p);


// ============================================================
// QUERIES
// ============================================================

// ------------------------------------------------------------
// Q1 - Graph pattern: customers who bought a complete outfit
// Finds the closed pattern customer -> product -PAIRS_WITH-> product <- same customer,
// i.e. customers who bought both items of a stylist outfit pair.
// Returns one row per outfit pair with the list of these customers.
// Expected: 6 rows - Basic Tee + Slim Fit Jeans (Jana, Lucie, Klara),
// Oversized Tee + Urban Sneaker (Eva, Tomas), Basic Tee + Canvas Sneaker (Lucie),
// Linen Tee + Regular Jeans (Jakub), Oversized Tee + Relaxed Jeans (Eva),
// Skinny Black Jeans + Chelsea Boot (Martin). The pairs Slim Fit Jeans + Urban Sneaker
// and Relaxed Jeans + Running Shoe are missing: nobody bought both items.
// Petr bought Basic Tee and Urban Sneaker, which are not a pair, so he is not listed.
// ------------------------------------------------------------
MATCH (c:Customer)-[:BOUGHT]->(a:Product)-[:PAIRS_WITH]->(b:Product)<-[:BOUGHT]-(c)
RETURN a.name AS item_1, b.name AS item_2, collect(c.name) AS customers
ORDER BY size(customers) DESC, item_1, item_2;

// ------------------------------------------------------------
// Q2 - Multi-hop: "customers who bought what you bought also bought ..."
// Follows the 3-hop chain Petr -BOUGHT-> product <-BOUGHT- other customer
// -BOUGHT-> recommended product, and drops products Petr already owns.
// The relationship chain is the information need itself: a product is recommended
// only because it is connected to Petr through a customer with the same purchase.
// Returns the recommended products ranked by the number of such customers.
// Expected: 7 rows - Slim Fit Jeans 3 (Jana, Klara, Lucie), Oversized Tee 2
// (Eva, Tomas), then Linen Tee, Relaxed Jeans, Canvas Sneaker, Running Shoe and
// Chelsea Boot with 1 each. Regular Jeans and Leather Boot are not recommended:
// they were bought only by Martin and Jakub, who share no purchase with Petr.
// ------------------------------------------------------------
MATCH (me:Customer {id: 'cust-07'})-[:BOUGHT]->(:Product)<-[:BOUGHT]-(other:Customer)
      -[:BOUGHT]->(rec:Product)
WHERE other <> me
  AND NOT EXISTS { (me)-[:BOUGHT]->(rec) }
RETURN rec.id AS product_id, rec.name AS recommended_product,
       count(DISTINCT other) AS similar_customers,
       collect(DISTINCT other.name) AS bought_by
ORDER BY similar_customers DESC, product_id;

// ------------------------------------------------------------
// Q3 - Aggregation: sales of every category including all its subcategories
// For each category, walks down the category tree (SUBCATEGORY_OF*0.. - the
// category itself and all subcategories at any depth) to the products and their
// purchases, and aggregates them.
// Returns per category: number of purchases, units sold, revenue in CZK
// (quantity x price paid) and number of distinct customers, ordered by revenue.
// Expected: 7 rows - Catalog 23 / 27 / 39711 / 8, Footwear 8 / 8 / 22020 / 7,
// Clothing 15 / 19 / 17691 / 8, Sneakers 5 / 5 / 11050 / 4, Boots 3 / 3 / 10970 / 3,
// Jeans 7 / 8 / 10420 / 6, T-Shirts 8 / 11 / 7271 / 7.
// Every parent is the sum of its children (Clothing = T-Shirts + Jeans,
// Catalog = Clothing + Footwear), except the customer count, which is distinct.
// ------------------------------------------------------------
MATCH (cat:Category)<-[:SUBCATEGORY_OF*0..]-(:Category)<-[:IN_CATEGORY]-(p:Product)
      <-[b:BOUGHT]-(c:Customer)
RETURN cat.name AS category,
       count(b) AS purchases,
       sum(b.quantity) AS units,
       sum(b.quantity * b.price) AS revenue_czk,
       count(DISTINCT c) AS customers
ORDER BY revenue_czk DESC;

// ------------------------------------------------------------
// Q4 - Path: who brought this customer to the shop (referral chain)
// Finds the path of REFERRED relationships of any length that ends at Jakub
// (cust-18) and starts at a customer who was not referred by anybody, i.e. the
// person who started the chain.
// Returns the customers on the path in order, the date of every referral on it
// and the number of hops.
// Expected: 1 row - [Jana Novakova, Petr Svoboda, Eva Dvorakova, Jakub Horak],
// dates [2026-08-20, 2026-09-05, 2026-10-01], hops 3.
// Lucie, Klara and Martin are in the referral tree too, but not on this path.
// ------------------------------------------------------------
MATCH path = (root:Customer)-[:REFERRED*]->(:Customer {id: 'cust-18'})
WHERE NOT EXISTS { ()-[:REFERRED]->(root) }
RETURN [n IN nodes(path) | n.name] AS referral_chain,
       [r IN relationships(path) | toString(r.date)] AS referral_dates,
       length(path) AS hops;

// ------------------------------------------------------------
// Q5 - Domain query: verified-purchase ratings
// Shops show "verified purchase" reviews because a review from somebody who
// never bought the product is less trustworthy. For every reviewed product,
// a review counts as verified when its author also has a BOUGHT relationship
// to the same product.
// Returns per product: number of all reviews and their average rating, number of
// verified reviews and their average rating, ordered by the verified average.
// Expected: 5 rows - Chelsea Boot 2 / 3.5 / 1 / 5.0, Basic Tee 3 / 3.33 / 2 / 4.5,
// Urban Sneaker 2 / 4.5 / 2 / 4.5, Slim Fit Jeans 2 / 2.5 / 1 / 4.0,
// Regular Jeans 1 / 4.0 / 1 / 4.0. For Chelsea Boot, Basic Tee and Slim Fit Jeans
// a low rating from a non-buyer pulls the average down, the verified average
// ignores it.
// ------------------------------------------------------------
MATCH (c:Customer)-[r:REVIEWED]->(p:Product)
WITH p, r, EXISTS { (c)-[:BOUGHT]->(p) } AS verified
RETURN p.id AS product_id, p.name AS product,
       count(r) AS reviews,
       round(avg(r.rating), 2) AS avg_rating,
       sum(CASE WHEN verified THEN 1 ELSE 0 END) AS verified_reviews,
       round(avg(CASE WHEN verified THEN r.rating END), 2) AS avg_verified_rating
ORDER BY avg_verified_rating DESC, product_id;