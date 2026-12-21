# Shortcuts. Credentials come from .env (see .env.example); nothing secret lives here.
PY   := .venv/bin/python
DBT  := $(CURDIR)/.venv/bin/dbt
ENV  := set -a; [ -f .env ] && . ./.env; set +a;

.PHONY: setup load dbt enrich airflow-up airflow-down

setup:            ## create .venv and install pinned dependencies
	python3 -m venv .venv
	$(PY) -m pip install -r requirements.txt

load:             ## (re)load RAW from S3; COPY INTO skips files it already loaded
	$(ENV) $(PY) scripts/run_sql.py snowflake/05_copy_into.sql

dbt:              ## build staging + marts (+ tests), then the AI mart
	$(ENV) cd dbt && $(DBT) build --exclude tag:ai --profiles-dir . && $(DBT) build --select tag:ai --profiles-dir .

enrich:           ## label SAMPLE_N new reviews with Claude Haiku 4.5
	$(ENV) $(PY) ai/enrich_reviews_claude.py

airflow-up:       ## build and start Airflow (UI on http://localhost:8080, admin/admin)
	cd airflow && docker compose up -d --build

airflow-down:
	cd airflow && docker compose down
