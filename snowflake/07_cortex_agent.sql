-- =====================================================================
-- Step 9 — Cortex Agent over the ZOMATO_ORDERS_SV semantic view.
-- Created by DBT_ROLE (owner); ZOMATO_ANALYST gets USAGE to chat with it.
-- Shows up for those roles in Snowsight (AI & ML → Agents) and Snowflake CoWork.
-- =====================================================================
USE ROLE DBT_ROLE;

CREATE AGENT IF NOT EXISTS ZOMATO.MARTS.ZOMATO_ORDERS_AGENT
  COMMENT = 'Answers questions about Zomato orders, GMV, cancellations, delivery, restaurants, customers and dishes.'
  PROFILE = '{"display_name": "Zomato Orders Analyst", "color": "red"}'
  FROM SPECIFICATION
  $$
  models:
    orchestration: auto

  orchestration:
    budget:
      seconds: 60
      tokens: 16000

  instructions:
    orchestration: >-
      Use the ZomatoOrders tool for every question about orders, revenue, GMV,
      sales, AOV, cancellations, refunds, delivery times, restaurants, cities,
      cuisines, customers or dishes. Do not answer data questions from memory.
    response: >-
      GMV, revenue and sales always mean DELIVERED orders only (exclude
      Cancelled and Refunded) unless the user explicitly asks for gross sales
      or all orders; say so when you report GMV. All money is in Indian rupees
      (INR): show amounts with the ₹ symbol and Indian digit grouping
      (e.g. ₹53,66,98,846), or in lakh/crore for large totals. Round money to
      2 decimals and rates to percentages with 2 decimals. Keep answers short
      and state the filters you applied.
    sample_questions:
      - question: "What are the top 10 cities by GMV?"
      - question: "What is the cancellation rate by payment method?"
      - question: "Which 10 restaurants generate the most revenue?"

  tools:
    - tool_spec:
        type: "cortex_analyst_text_to_sql"
        name: "ZomatoOrders"
        description: >-
          Text-to-SQL over the Zomato orders semantic view: orders, delivered
          GMV, AOV, cancellations, refunds, delivery minutes, restaurants,
          customers (age segment, income) and dishes (veg/non-veg).

  tool_resources:
    ZomatoOrders:
      semantic_view: "ZOMATO.MARTS.ZOMATO_ORDERS_SV"
      execution_environment:
        type: "warehouse"
        warehouse: "ZOMATO_WH"
        query_timeout: 60
  $$;

-- Let the read-only analyst role chat with it.
USE ROLE ACCOUNTADMIN;
GRANT USAGE ON AGENT ZOMATO.MARTS.ZOMATO_ORDERS_AGENT TO ROLE ZOMATO_ANALYST;
