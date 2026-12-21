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

- ✅ **AI answers match the warehouse**: GMV equal to `MART_DAILY_CITY_REVENUNE` in all 552 cities (₹4,418,169,887).
- ✅ **Re-run safe**: re-running `COPY INTO` loaded **0 new rows**.
- ✅ **Merged, not recreated**: `FCT_ORDERS` and `FACT_ORDER_ITEMS` kept their original grant timestamps through a full rebuild.
- ✅ **All green**: `reload_raw → dbt_build_core → enrich_reviews → dbt_build_ai` on Airflow 3.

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

## Engineering decisions

Every choice below answers one question: *would I trust this pipeline with a real company's numbers?*

### Correct answers, not just fast ones
| Decision | Why it matters |
|---|---|
| **Semantic layer under the LLM**: metrics defined once (GMV = delivered orders only), joins declared, 12 verified queries | "Revenue" means the same thing every time, so Cortex Analyst can't quietly pick a different definition |
| **AI answers checked against the warehouse** | The semantic view's GMV matches the dbt marts for all 552 cities, so the English answers are verifiably the same numbers finance would see |
| **LLM labels checked against ground truth**: Claude never sees star ratings; I used them afterwards to audit its sentiment labels | Negative reviews average 1.58★ and positive 4.62★, independent evidence the labels are right |

### Reliable by design
| Decision | Why it matters |
|---|---|
| **Idempotent loads**: `COPY INTO` with load history; explicit file name where a folder holds test files | Re-running the pipeline adds zero duplicate rows; the whole platform can be rebuilt from scratch by replaying the scripts |
| **Incremental MERGE facts** on a unique key | Daily runs merge only new orders into the 10M-row fact tables instead of rebuilding them |
| **dbt tests as a gate**: `unique`, `not_null`, `relationships`, `accepted_values` | A failed test stops the DAG before bad data reaches the business layer |
| **One orchestrated DAG**: load → transform → enrich → AI mart | The full pipeline runs end to end in 47 seconds on Airflow 3 |
| **Pinned, reproducible environment** | Same Airflow and dbt versions on every machine and in Docker |

### Secure and cost-aware
| Decision | Why it matters |
|---|---|
| **Keyless S3 access**: IAM role locked to Snowflake's IAM user and an external ID | No AWS keys exist anywhere to leak |
| **Least-privilege analyst role** with dbt-managed grants | Analysts can query the business layer but not raw data |
| **Structured, budgeted LLM calls**: Claude Haiku 4.5 with a strict tool schema, only unlabelled reviews, capped per run | Output is always valid, typed data, and spend can't run away |
| **Key-pair auth** for dbt, Airflow and Python | No passwords in configs |
| **Resource monitor + budget alerts** | The warehouse suspends itself at 20 credits/month |

## Challenges I solved

Bugs that don't throw errors are the dangerous ones. Each of these looked fine until I checked.

**1. A stray file would have polluted production data.**
The S3 restaurants folder held a small test file (3 made-up Tokyo rows) next to the real data, and the original restaurant load read every file in the folder.
→ The restaurant load now names its file explicitly, in both the SQL scripts and the Airflow DAG, so only `restaurant.csv` can reach the raw restaurants table.

**2. Access silently disappeared after rebuilds.**
The read-only analyst role couldn't query the new review mart: it was built after the role's one-time `GRANT`. Rebuilds cause the same problem, because dbt recreates tables and a recreated table loses its grants.
→ Grants are declared in dbt (`+grants`), so every build re-applies them. Verified on a full DAG run: dbt re-granted access on every rebuilt mart, including the review mart.

**3. A security test passed when it should have failed.**
My first check showed the read-only role reading raw data. The cause: Snowflake's default secondary roles (`DEFAULT_SECONDARY_ROLES = ('ALL')`) quietly added my admin permissions to the session.
→ I re-tested with secondary roles disabled. The role is correctly limited: it can query the marts, but not raw data, and can't write. I documented the caveat for anyone who holds broader roles.

**4. Re-running setup would have broken the AWS connection.**
`CREATE OR REPLACE` on the storage integration generates a new external ID, which no longer matches the IAM trust policy, so Snowflake loses access to S3.
→ The integration is created with `IF NOT EXISTS`, so setup scripts are safe to re-run without touching AWS.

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
- **Verify the AI with data it never saw.** Auditing Claude's sentiment labels against star ratings turned "looks right" into evidence.

---

## Acknowledgements

The dataset and the original pipeline layout come from [Darshil Parmar's Zomato data engineering project](https://github.com/darshilparmar/zomato-ai-data-engineering-end-to-end-project). This version adds the semantic layer and Cortex Analyst, Claude-based review enrichment, validation of the AI outputs, access and cost controls, key-pair auth, and a reproducible Airflow and dbt setup.

## License

My additions are [MIT-licensed](LICENSE); portions from the original project remain under its author's terms.

## Author

**Sahithya Marreddy**, The University of Texas at Dallas
[linkedin.com/in/sahithya-marreddy](https://www.linkedin.com/in/sahithya-marreddy) · [Sahithya.Marreddy@utdallas.edu](mailto:Sahithya.Marreddy@utdallas.edu)
