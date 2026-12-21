# RUNBOOK: build the Zomato AI pipeline yourself, start to finish

The code is ready to run. These are the steps only **you** can do (accounts, keys, console clicks).
Follow them in order; each step says how to check it worked.

Estimated time: 2–3 hours. Cost: close to zero on a Snowflake trial if you keep `SAMPLE_N` small
(Claude Haiku 4.5 costs well under a cent per review).

---

## 0 · Install

| Tool | Why | Check |
|---|---|---|
| Git | get the code | `git --version` |
| Python 3.10+ | dbt + the enrichment job | `python3 --version` |
| Docker Desktop (running) | Airflow | `docker info` |
| AWS account | S3 data lake | console.aws.amazon.com |
| Snowflake account on **AWS**, same region as your bucket | warehouse | you can log into Snowsight |
| Anthropic API key | review enrichment | console.anthropic.com → API keys |

```bash
make setup                 # python3 -m venv .venv && pip install -r requirements.txt
cp .env.example .env       # fill it in (step 4); .env is git-ignored
```

## 1 · Get the data

Download the seven CSVs from the
[dataset folder](https://drive.google.com/drive/folders/1FEnGWMHhHzzTUCZOw1-YnH2v3DMuM-rs)
into `data/` (git-ignored, ~2.3 GB):
`restaurant.csv, users.csv, food.csv, menu.csv, orders.csv, order_items.csv, reviews.csv`.

## 2 · AWS: S3 bucket + IAM role

1. **S3 → Create bucket** in your Snowflake region. Keep "Block all public access" ON.
2. Upload one CSV per folder:
   ```
   raw/restaurants/restaurant.csv   raw/users/users.csv   raw/food/food.csv   raw/menu/menu.csv
   raw/orders/orders.csv            raw/order_items/order_items.csv          raw/reviews/reviews.csv
   ```
   Big files are easier with the CLI: `aws s3 cp data/orders.csv s3://<BUCKET>/raw/orders/`.
   Keep only `restaurant.csv` in `raw/restaurants/` (the loads name that file explicitly anyway).
3. **IAM → Policies → Create policy → JSON**: paste `aws/iam/s3-read-policy.json` with `<BUCKET>` replaced.
4. **IAM → Roles → Create role → Custom trust policy**: paste
   `aws/iam/snowflake-role-trust-policy-initial.json` with your 12-digit account id, attach the policy,
   and **copy the role ARN**.

## 3 · Snowflake: run the SQL files in Snowsight as ACCOUNTADMIN

1. `snowflake/01_setup.sql` → ends with `setup complete`. Creates `ZOMATO_WH` (X-Small, standard,
   60 s auto-suspend), database `ZOMATO`, schemas, `DBT_ROLE` and the read-only `ZOMATO_ANALYST`.
2. `snowflake/02_storage_integration.sql`: replace `<ROLE_ARN>` and `<BUCKET>`, run it **once**, and copy
   `STORAGE_AWS_IAM_USER_ARN` and `STORAGE_AWS_EXTERNAL_ID` from the `DESC INTEGRATION` output.
3. **AWS IAM → your role → Trust relationships → Edit**: paste
   `aws/iam/snowflake-role-trust-policy-final.json` with those two values.
   ⚠️ The script uses `CREATE … IF NOT EXISTS`; never switch it to `CREATE OR REPLACE`, because that
   rotates the external id and breaks the trust.
4. `snowflake/03_stage_and_formats.sql`: replace `<BUCKET>`. The final `LIST` must show all seven
   folders; "access denied" means step 3 is wrong.
5. `snowflake/04_raw_tables.sql`
6. `snowflake/05_copy_into.sql` → 10,000,000 orders, 22,998,179 order items, 300,000 reviews,
   148,541 restaurants. Safe to re-run: Snowflake skips files it has already loaded.

Your **account identifier** for `.env`: Snowsight → account menu → *View account details*
(looks like `ORGNAME-ACCOUNTNAME`).

## 4 · Connect from your machine

Fill `.env` (see `.env.example` for every variable). Two ways to authenticate:

- **Password:** set `SNOWFLAKE_PASSWORD`.
- **Key pair (recommended, no MFA prompts):**
  ```bash
  mkdir -p ~/.snowflake/keys && cd ~/.snowflake/keys
  openssl genrsa 2048 | openssl pkcs8 -topk8 -inform PEM -out rsa_key.p8 -nocrypt
  openssl rsa -in rsa_key.p8 -pubout -out rsa_key.pub && chmod 600 rsa_key.p8
  ```
  In Snowsight: `ALTER USER "<your user name>" SET RSA_PUBLIC_KEY='<rsa_key.pub without the header lines>';`
  (find the name with `SELECT CURRENT_USER();`; it can differ from your login and is case-sensitive).
  Then set `SNOWFLAKE_PRIVATE_KEY_PATH=~/.snowflake/keys/rsa_key.p8` and leave the password empty.

## 5 · dbt: build Silver + Gold

```bash
cd dbt && set -a && . ../.env && set +a
dbt debug --profiles-dir .                         # "All checks passed!"
dbt build --exclude tag:ai --profiles-dir .        # 16 models + 16 tests = PASS=32
```
Or from the root: `make dbt` (also builds the AI mart). Every build re-grants `SELECT` on the marts to
`ZOMATO_ANALYST` (`+grants` in `dbt_project.yml`; the role comes from `01_setup.sql`).

## 6 · AI layer: Claude review enrichment

```bash
SAMPLE_N=50 make enrich        # labels 50 not-yet-labelled reviews → ZOMATO.AI.REVIEW_ENRICHED
cd dbt && dbt build --select tag:ai --profiles-dir .   # builds MART_REVIEW_INSIGHTS
```
Each run only sends reviews that aren't labelled yet; `SAMPLE_N=0` sends nothing.

## 7 · Semantic view + Cortex Analyst

1. In Snowsight, validate, then create, the semantic view from `snowflake/06_semantic_view.yaml`:
   ```sql
   CALL SYSTEM$CREATE_SEMANTIC_VIEW_FROM_YAML('ZOMATO.MARTS', $$<file contents>$$, TRUE);   -- validate
   CALL SYSTEM$CREATE_SEMANTIC_VIEW_FROM_YAML('ZOMATO.MARTS', $$<file contents>$$, FALSE);  -- create
   ```
2. Check it: `SELECT * FROM SEMANTIC_VIEW(ZOMATO.MARTS.ZOMATO_ORDERS_SV DIMENSIONS orders.order_city METRICS orders.gmv) ORDER BY gmv DESC LIMIT 10;`
   should match `MART_DAILY_CITY_REVENUNE` (Bangalore first).
3. Open Cortex Analyst in Snowsight, pick `ZOMATO.MARTS.ZOMATO_ORDERS_SV`, and ask
   *"What are the top 10 cities by GMV?"* or *"What is the cancellation rate by payment method?"*
4. Optional: `snowflake/07_cortex_agent.sql` creates a Cortex Agent over the same view. **It only runs
   on accounts with billing enabled**; trial accounts get "Access denied for trial accounts".

## 8 · Access and cost controls

`snowflake/09_access_and_cost_controls.sql` (replace `<YOUR_USER>` and `<YOUR_EMAIL>`):
- `ZOMATO_ANALYST`: read-only role for the marts, the semantic view and Cortex.
  Your user has `DEFAULT_SECONDARY_ROLES = ('ALL')`, so test it with `USE SECONDARY ROLES NONE;`.
- A resource monitor on `ZOMATO_WH`: notify at 80%, suspend at 100% of 20 credits/month.
- An account budget of 30 credits/month with email alerts (alerts only; it never suspends anything).

## 9 · Airflow: run the whole thing as one DAG

```bash
cp airflow/example.env airflow/.env     # same values; for key-pair set SNOWFLAKE_KEY_DIR + SNOWFLAKE_PRIVATE_KEY_PATH
make airflow-up                         # builds once (~35 s), then http://localhost:8080  (admin / admin)
```
Un-pause **zomato_batch** → **Trigger**. All four tasks should turn green:
`reload_raw → dbt_build_core → enrich_reviews → dbt_build_ai`. Stop with `make airflow-down`.

## 10 · Shut down so nothing costs money

- Snowflake: the warehouse auto-suspends after 60 s, and the resource monitor caps it at 20 credits/month.
- Airflow: `make airflow-down` (its daily schedule would otherwise keep reloading and rebuilding).
- Claude: keep `SAMPLE_N` small.
- AWS: delete the bucket when you're done if you want $0.

---

## Troubleshooting

| Symptom | Cause → fix |
|---|---|
| `AI_SENTIMENT` / `AI_COMPLETE` / Cortex Agent: "not available for trial accounts" | Trial restriction. Enrichment uses Claude via the API instead; the agent needs billing. Cortex Analyst works on trials. |
| `SHOW WAREHOUSES` shows type `ADAPTIVE` with no size or auto-suspend | Seen on our new account. `01_setup.sql` sets `WAREHOUSE_TYPE = 'STANDARD'`; recreate the warehouse if yours is adaptive. |
| `GRANT ROLE … TO USER` says the user does not exist | `CURRENT_USER()` can be lower-case; quote it (`01_setup.sql` already does). |
| Docker build hangs at "Preparing metadata" for `dbt-core-experimental-parser` | dbt 1.12 needs it and it has no Linux wheel. The image pins dbt 1.11. |
| dbt: `takes no keyword argument 'arguments'` | dbt < 1.10. The tests use the newer `arguments:` syntax; use dbt 1.11. |
| A read works as `ZOMATO_ANALYST` that shouldn't | Secondary roles are on. `USE SECONDARY ROLES NONE;` |

## What changed vs. the original repo

| Problem | Fix |
|---|---|
| `profiles.yml` was missing (git-ignored), so dbt and the DAG couldn't connect | Added one that reads env vars; password **or** key-pair auth |
| Airflow containers lacked `SNOWFLAKE_WAREHOUSE/DATABASE/SCHEMA/ROLE` | Added to `docker-compose.yaml` with defaults |
| `SAMPLE_N` was hard-coded | Read from the environment |
| AI job connected without a role | Uses `SNOWFLAKE_ROLE` (default `DBT_ROLE`) |
| `DBT_ROLE` had no rights on the stage / file format / RAW tables | Grants in `03` and `04` |
| OpenAI enrichment | Replaced by `ai/enrich_reviews_claude.py` (Claude Haiku 4.5); the DAG and image now use it |
| Restaurant COPY picked up every file in the folder | Loads `FILES = ('restaurant.csv')` only, in `05` and the DAG |
| Airflow image could change Airflow's version; dbt 1.12 hung on Linux | Pinned `apache-airflow==${AIRFLOW_VERSION}` and dbt 1.11 |
| Every service built its own copy of the image | One shared image name in `docker-compose.yaml` |
| Grants vanished when dbt recreated tables | `+grants` in `dbt_project.yml` |
| Trailing comma in `stg_reviews.sql` | Fixed |
