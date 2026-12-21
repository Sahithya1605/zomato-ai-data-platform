-- =====================================================================
-- Access and cost controls (run as ACCOUNTADMIN, after 06/07).
--   1. ZOMATO_ANALYST: read-only role for Cortex Analyst / BI users
--   2. Resource monitor on ZOMATO_WH: 20 credits/month, notify 80%, suspend 100%
--   3. Account budget: 30 credits/month with email alerts (covers Cortex too)
-- >>> EDIT <YOUR_USER> (CURRENT_USER() value) and <YOUR_EMAIL> (verified email) <<<
-- =====================================================================
USE ROLE ACCOUNTADMIN;

-- 1 · Read-only analyst role --------------------------------------------
CREATE ROLE IF NOT EXISTS ZOMATO_ANALYST;   -- also in 01_setup.sql
GRANT USAGE ON WAREHOUSE ZOMATO_WH TO ROLE ZOMATO_ANALYST;
GRANT USAGE ON DATABASE ZOMATO TO ROLE ZOMATO_ANALYST;
GRANT USAGE ON SCHEMA ZOMATO.MARTS TO ROLE ZOMATO_ANALYST;
GRANT SELECT ON SEMANTIC VIEW ZOMATO.MARTS.ZOMATO_ORDERS_SV TO ROLE ZOMATO_ANALYST;
-- Table grants are (re)applied by dbt on every build: +grants in dbt/dbt_project.yml.
GRANT SELECT ON ALL TABLES IN SCHEMA ZOMATO.MARTS TO ROLE ZOMATO_ANALYST;
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_USER TO ROLE ZOMATO_ANALYST;
-- Only if you ran 07_cortex_agent.sql (the agent needs billing enabled to run):
-- GRANT USAGE ON AGENT ZOMATO.MARTS.ZOMATO_ORDERS_AGENT TO ROLE ZOMATO_ANALYST;
GRANT ROLE ZOMATO_ANALYST TO USER "<YOUR_USER>";

-- Caveat: users default to DEFAULT_SECONDARY_ROLES = ('ALL'), so a user who ALSO holds
-- DBT_ROLE/ACCOUNTADMIN can still read everything while ZOMATO_ANALYST is the primary
-- role. For real least privilege, grant ZOMATO_ANALYST to users with no other roles, or:
--   ALTER USER "<YOUR_USER>" SET DEFAULT_SECONDARY_ROLES = ();
-- Check it in a session with:  USE SECONDARY ROLES NONE;

-- 2 · Resource monitor on the warehouse ---------------------------------
CREATE RESOURCE MONITOR IF NOT EXISTS ZOMATO_WH_MONITOR WITH
  CREDIT_QUOTA = 20
  FREQUENCY = MONTHLY
  START_TIMESTAMP = IMMEDIATELY
  NOTIFY_USERS = ("<YOUR_USER>")
  TRIGGERS ON 80 PERCENT DO NOTIFY
           ON 100 PERCENT DO SUSPEND;
ALTER WAREHOUSE ZOMATO_WH SET RESOURCE_MONITOR = ZOMATO_WH_MONITOR;

-- 3 · Account budget (all credits, including Cortex / AI services) -----
-- A budget only alerts; it never stops anything. Numbers lag by a few hours.
CREATE NOTIFICATION INTEGRATION IF NOT EXISTS ZOMATO_BUDGET_EMAIL
  TYPE = EMAIL ENABLED = TRUE
  ALLOWED_RECIPIENTS = ('<YOUR_EMAIL>');
GRANT USAGE ON INTEGRATION ZOMATO_BUDGET_EMAIL TO APPLICATION SNOWFLAKE;
CALL SNOWFLAKE.LOCAL.ACCOUNT_ROOT_BUDGET!ACTIVATE();
CALL SNOWFLAKE.LOCAL.ACCOUNT_ROOT_BUDGET!SET_SPENDING_LIMIT(30);
CALL SNOWFLAKE.LOCAL.ACCOUNT_ROOT_BUDGET!SET_EMAIL_NOTIFICATIONS('ZOMATO_BUDGET_EMAIL', '<YOUR_EMAIL>');
