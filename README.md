# Ask a 35-million-row food-delivery warehouse questions in plain English

![Snowflake](https://img.shields.io/badge/Snowflake-29B5E8?logo=snowflake&logoColor=white)
![dbt](https://img.shields.io/badge/dbt-1.11-FF694B?logo=dbt&logoColor=white)
![Airflow](https://img.shields.io/badge/Apache%20Airflow-3.0-017CEE?logo=apacheairflow&logoColor=white)
![AWS S3](https://img.shields.io/badge/AWS-S3-569A31?logo=amazons3&logoColor=white)
![Python](https://img.shields.io/badge/Python-3.10%2B-3776AB?logo=python&logoColor=white)
![Claude](https://img.shields.io/badge/Claude-Haiku%204.5-D97757?logo=anthropic&logoColor=white)
![Cortex Analyst](https://img.shields.io/badge/Snowflake-Cortex%20Analyst-29B5E8?logo=snowflake&logoColor=white)

An end-to-end batch platform on **AWS S3 → Snowflake → dbt → Airflow**, with an AI layer on top:
Claude labels customer reviews, and **Snowflake Cortex Analyst** turns English questions into SQL over a
governed semantic view of the star schema.

![Cortex Analyst answering a question](docs/screenshots/01_cortex_analyst_answer.png)
<sub>Question asked in English → Cortex Analyst wrote the SQL from the semantic view → answer computed over 10M orders.</sub>

▶ **Demo video:** coming soon

---

## Results at a glance

| | |
|---|---|
| **Data volume** | 10,000,000 orders · 22,998,179 order items · 300,000 reviews · 148,541 restaurants · 552 cities (**~35.1M rows**) |
| **dbt** | **32 / 32** nodes passing (16 models + 16 data tests) |
| **Top 3 cities by GMV** | Bangalore ₹536.7M · Delhi ₹407.1M · Chennai ₹355.6M |

> Orders, order items and reviews are **synthetic** (generated); restaurants, menus, dishes and users come from a
> public food-delivery dataset. GMV = delivered orders only, in INR.

### Proven, not just claimed

- ✅ **AI answers match the warehouse**: the semantic view that Cortex Analyst queries returns the same GMV as the dbt mart `MART_DAILY_CITY_REVENUNE` for all 552 cities (₹4,418,169,887 total).
- ✅ **Idempotent loads**: re-running `COPY INTO` from the Airflow DAG loaded **0 new rows**.
- ✅ **Incremental, not rebuilt**: `FCT_ORDERS` and `FACT_ORDER_ITEMS` kept their original grant timestamps through a full rebuild, so they were MERGEd into, not recreated.
- ✅ **One DAG, all green**: `reload_raw → dbt_build_core → enrich_reviews → dbt_build_ai` on Airflow 3.

### Review enrichment: sample of 300 reviews

Claude Haiku 4.5 labelled each review with sentiment, topic and key issue. I used the customers' **star ratings**
(which Claude never saw) to sanity-check the labels:

| Sentiment | Reviews | Avg star rating |
|---|---:|---:|
| positive | 194 | 4.62 ★ |
| neutral | 42 | 3.00 ★ |
| negative | 64 | 1.58 ★ |

Finding: **pricing is the only topic with mostly negative reviews (17 of 25)**.

---

## Architecture

```mermaid
flowchart LR
    S3[("AWS S3<br/>raw/&lt;table&gt;/*.csv")]
    RAW["Snowflake RAW<br/>(Bronze)"]
    STG["dbt staging views<br/>(Silver)"]
    MARTS["dbt marts: star schema<br/>(Gold)"]
    SV["Semantic view<br/>ZOMATO_ORDERS_SV"]
    CA["Cortex Analyst<br/>English → SQL"]
    CL["Claude Haiku 4.5<br/>review enrichment"]
    AI["AI.REVIEW_ENRICHED"]
    AF{{"Airflow DAG<br/>(daily)"}}

    S3 -->|"storage integration<br/>IAM role + external ID"| RAW
    RAW -->|dbt| STG
    STG -->|dbt| MARTS
    MARTS --> SV --> CA
    RAW -->|reviews| CL --> AI
    AI -->|"dbt (tag:ai)"| MARTS

    AF -.-> RAW
    AF -.-> STG
    AF -.-> CL
    AF -.-> MARTS
```

<details><summary>Static diagram (fallback)</summary>

![Architecture](docs/architecture.png)

</details>

---

## See it working

**Orchestration**: the whole pipeline as one Airflow DAG

![Airflow DAG](docs/screenshots/08_airflow_dag.png)

**The SQL Cortex Analyst wrote**, matched to a verified query

![Generated SQL](docs/screenshots/02_cortex_generated_sql.png)

**Bronze vs Silver**: messy source values next to what dbt cleaned (`'--'` → `NULL`, `'₹ 300'` → `300`)

![Bronze vs Silver](docs/screenshots/04_bronze_vs_silver.png)

<details><summary>More screenshots</summary>

**Row counts loaded from S3**
![Raw row counts](docs/screenshots/03_raw_row_counts.png)

**Claude's labels next to each review**
![Claude review labels](docs/screenshots/05_claude_review_labels.png)

**Gold layer: GMV by city**
![GMV by city](docs/screenshots/06_gmv_by_city.png)

**Semantic view: logical tables and relationships**
![Semantic view diagram](docs/screenshots/07_semantic_view_diagram.png)

</details>

---

## What makes it more than a tutorial

- **Re-runnable loads**: `COPY INTO` relies on Snowflake's load history, and the restaurant load names its file explicitly, so a stray file in the same S3 folder can't sneak in.
- **Incremental facts**: `fct_orders` and `fact_order_items` use `incremental_strategy='merge'` on a unique key.
- **Keyless S3 access**: a storage integration assumes an IAM role guarded by an external ID; no AWS keys are stored anywhere.
- **Tests as a gate**: `unique`, `not_null`, `relationships` and `accepted_values` run in every build, and a failure stops the DAG.
- **A semantic layer for the LLM**: metrics are defined once (GMV = delivered only), joins are declared, and 12 verified queries anchor Cortex Analyst's SQL.
- **Bounded LLM spend**: enrichment uses a strict tool schema, sends only unlabelled reviews, and caps each run with `SAMPLE_N`.
- **Read-only analyst role**: `ZOMATO_ANALYST` can query the marts and semantic view but not `RAW`, and dbt re-applies its grants on every build. Snowflake's default `DEFAULT_SECONDARY_ROLES = ('ALL')` means a user who also holds other roles still sees everything, so the restriction only holds for users without them.
- **Cost guardrails**: a resource monitor suspends `ZOMATO_WH` at 20 credits/month, and an account budget emails at 30 ([`09_access_and_cost_controls.sql`](snowflake/09_access_and_cost_controls.sql)).
- **Key-pair auth**: dbt, Airflow and the Python job accept a private key instead of a password.

---

## Problems I hit and how I solved them

1. **My Snowflake trial expired.** I rebuilt everything in a new account. Every SQL file is re-runnable, so it was a replay, not a rewrite. One difference: `CREATE WAREHOUSE` without a type gave me an *adaptive* warehouse there, so `01_setup.sql` now sets `WAREHOUSE_TYPE = 'STANDARD'`.
2. **The trial blocks Snowflake AI.** `AI_SENTIMENT`, `AI_CLASSIFY`, `AI_COMPLETE` and Cortex Agents return *"not available for trial accounts"*, so I moved review labelling to Claude via the API. Cortex Analyst does work on the trial. The Cortex Agent ([`07_cortex_agent.sql`](snowflake/07_cortex_agent.sql)) is created and ready, and runs once billing is enabled.
3. **IAM trust policy.** The trust `Principal` has to be Snowflake's IAM *user* ARN from `DESC INTEGRATION`, with its external ID as a condition. `CREATE OR REPLACE` on the integration rotates that ID, so the script uses `CREATE … IF NOT EXISTS`.
4. **Ambiguous revenue questions.** "Revenue" can mean gross or delivered sales, so I defined each metric once in the semantic view (GMV = delivered only) and added verified queries, so Cortex Analyst always uses the same definition.
5. **A 20-minute Docker build.** It looked like pip backtracking, but the log showed dbt 1.12 pulling `dbt-core-experimental-parser`, which has **no Linux wheel** and hung building from source. PyPI showed every 1.11.x avoids it, so I pinned dbt 1.11 (1.8 was too old for the tests' `arguments:` syntax). The build now takes ~35 s.

---

## Repo structure

```
├── aws/iam/                 # IAM policy + trust-policy templates
├── snowflake/               # run in order in Snowsight: setup → integration → stage → RAW → COPY,
│                            #   06 semantic view, 07 Cortex Agent, 08 demo queries, 09 access + cost controls
├── dbt/                     # staging (Silver) + marts (Gold), tests, grants
├── ai/enrich_reviews_claude.py  # Claude Haiku 4.5 review labelling → ZOMATO.AI
├── airflow/                 # Airflow 3 on Docker: Dockerfile, compose, dags/zomato_batch.py
├── scripts/run_sql.py       # run a .sql file with the same env vars as dbt
├── docs/                    # architecture diagram + screenshots
├── Makefile                 # setup / load / dbt / enrich / airflow-up
├── requirements.txt         # pinned, tested versions
└── .env.example             # every variable the code reads
```

---

## Run it yourself

1. **Prerequisites**: Snowflake on **AWS** (same region as your bucket), an AWS account, Python 3.10+, Docker, an Anthropic API key.
2. **Data → S3**: download the CSVs ([dataset folder](https://drive.google.com/drive/folders/1FEnGWMHhHzzTUCZOw1-YnH2v3DMuM-rs?usp=sharing)) to `s3://<BUCKET>/raw/<table>/`, and create the IAM policy and role from [`aws/iam/`](aws/iam/).
3. **Snowflake**: run `snowflake/01`–`05` as `ACCOUNTADMIN` (fill in `<ROLE_ARN>` and `<BUCKET>`), then create the semantic view from `06`.
4. **Local**: `make setup && cp .env.example .env`, then fill in `.env`.
5. **Build**: `make dbt`, then `SAMPLE_N=50 make enrich`.
6. **Orchestrate**: fill in `airflow/.env` from `airflow/example.env`, run `make airflow-up`, open http://localhost:8080 (admin / admin) and trigger `zomato_batch`.

<details><summary>Creating the semantic view</summary>

```sql
CALL SYSTEM$CREATE_SEMANTIC_VIEW_FROM_YAML('ZOMATO.MARTS', $$<contents of 06_semantic_view.yaml>$$, TRUE);   -- validate
CALL SYSTEM$CREATE_SEMANTIC_VIEW_FROM_YAML('ZOMATO.MARTS', $$<contents of 06_semantic_view.yaml>$$, FALSE);  -- create
```

Then open Cortex Analyst in Snowsight, pick `ZOMATO.MARTS.ZOMATO_ORDERS_SV`, and ask *"What are the top 10 cities by GMV?"*

</details>

The IAM handshake, key-pair setup, access controls and troubleshooting are in **[RUNBOOK.md](RUNBOOK.md)**.

---

## What I learned

- **Recreating a table silently drops its grants.** Declaring `+grants` in dbt makes access part of the build instead of a one-off fix.
- **An LLM writing SQL is only as good as the semantic layer under it.** Defining a metric once beat any prompt tweak, and checking answers against the marts is what made me trust them.
- **Read the log before fixing the guess.** The obvious explanation (pip backtracking) was wrong; the evidence pointed somewhere else.

---

## Credits

Built on the foundation of **Darshil Parmar's** Zomato data engineering project
([github.com/darshilparmar/zomato-ai-data-engineering-end-to-end-project](https://github.com/darshilparmar/zomato-ai-data-engineering-end-to-end-project)).
I extended it with Claude-based review enrichment (replacing OpenAI), the semantic view, Cortex Analyst and a
Cortex Agent, validation of the AI answers, the analyst role with dbt-managed grants, cost guardrails, key-pair
auth, a rebuild on a new Snowflake account, and the Airflow and tooling fixes.

## License

My additions are [MIT-licensed](LICENSE). The original project this builds on has no published licence,
so its portions remain under its author's terms.

## Author

**Sahithya Marreddy**, The University of Texas at Dallas
[linkedin.com/in/sahithya-marreddy](https://www.linkedin.com/in/sahithya-marreddy) · [Sahithya.Marreddy@utdallas.edu](mailto:Sahithya.Marreddy@utdallas.edu)
