-- =====================================================================
-- Demo queries: run these one at a time in a Snowsight worksheet to walk
-- through the pipeline layer by layer. Don't SELECT * from RAW.USERS in a
-- demo: the (synthetic) source data contains a password column.
-- =====================================================================
USE ROLE DBT_ROLE;
USE WAREHOUSE ZOMATO_WH;

-- 1 · The scale: every raw table and the grand total (runs in about a second)
SELECT tbl, row_count, SUM(row_count) OVER () AS total_rows
FROM (
  SELECT 'order_items' AS tbl, COUNT(*) AS row_count FROM ZOMATO.RAW.ORDER_ITEMS
  UNION ALL SELECT 'orders',      COUNT(*) FROM ZOMATO.RAW.ORDERS
  UNION ALL SELECT 'menu',        COUNT(*) FROM ZOMATO.RAW.MENU
  UNION ALL SELECT 'food',        COUNT(*) FROM ZOMATO.RAW.FOOD
  UNION ALL SELECT 'reviews',     COUNT(*) FROM ZOMATO.RAW.REVIEWS
  UNION ALL SELECT 'restaurants', COUNT(*) FROM ZOMATO.RAW.RESTAURANTS
  UNION ALL SELECT 'users',       COUNT(*) FROM ZOMATO.RAW.USERS
)
ORDER BY row_count DESC;

-- 2 · Straight from the S3 data lake (proves the keyless IAM integration)
LIST @ZOMATO.RAW.ZOMATO_RAW_STAGE;

-- 3 · Before and after: messy Bronze next to cleaned Silver, side by side
SELECT r.name                AS restaurant,
       r.city                AS raw_city,
       s.city                AS clean_city,
       r.rating              AS raw_rating,
       s.rating              AS clean_rating,
       r.cost                AS raw_cost,
       s.cost_for_two        AS clean_cost
FROM ZOMATO.RAW.RESTAURANTS r
JOIN ZOMATO.STAGING.STG_RESTAURANTS s
  ON s.restaurant_id = TRY_TO_NUMBER(r.id)
WHERE r.rating = '--' AND r.city LIKE '%,%'
LIMIT 10;

-- 4 · The Gold layer answers a business question
SELECT city,
       ROUND(SUM(gmv) / 1e6, 1) AS gmv_million_inr,
       SUM(orders)              AS total_orders
FROM ZOMATO.MARTS.MART_DAILY_CITY_REVENUNE
GROUP BY city
ORDER BY gmv_million_inr DESC
LIMIT 10;

-- 5 · The AI layer: each review next to the labels Claude gave it
SELECT s.comment,
       e.sentiment_label,
       e.topic,
       e.key_issue
FROM ZOMATO.AI.REVIEW_ENRICHED e
JOIN ZOMATO.STAGING.STG_REVIEWS s ON s.review_id = e.review_id
WHERE e.sentiment_label = 'negative'
LIMIT 10;

-- 6 · What customers complain about, as counts you can chart
SELECT topic, sentiment_label, COUNT(*) AS reviews
FROM ZOMATO.AI.REVIEW_ENRICHED
GROUP BY topic, sentiment_label
ORDER BY reviews DESC;

-- 7 · The semantic view: business terms instead of table names
SELECT *
FROM SEMANTIC_VIEW(
  ZOMATO.MARTS.ZOMATO_ORDERS_SV
  DIMENSIONS orders.order_city
  METRICS orders.gmv, orders.aov, orders.cancel_rate
)
ORDER BY gmv DESC
LIMIT 10;
