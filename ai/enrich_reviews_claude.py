import os
import snowflake.connector
from anthropic import Anthropic
from dotenv import load_dotenv

load_dotenv()

MODEL = "claude-haiku-4-5-20251001"

SAMPLE_N = int(os.getenv("SAMPLE_N", "5"))
TOPICS = ["food quality", "delivery", "pricing", "service", "packaging", "other"]
CLASSIFICATION_TOOL = "submit_review_classification"
client = None  # created lazily, so a run with nothing to enrich needs no API key

SYSTEM_PROMPT = f"""
You classify customer reviews for a food delivery app.

For the review you are given, return:
- sentiment_label: positive, negative, or neutral
- sentiment_score: a number between -1.0 and 1.0
- topic: one of {TOPICS}
- key_issue: a short phrase of 6 words or less that describes the main issue in the review, if any. If there is no issue, return null

Use the submit_review_classification tool to return the classification.
"""

def get_connection():
    params = dict(
        user=os.getenv("SNOWFLAKE_USER"),
        account=os.getenv("SNOWFLAKE_ACCOUNT"),
        role=os.getenv("SNOWFLAKE_ROLE", "DBT_ROLE"),
        warehouse=os.getenv("SNOWFLAKE_WAREHOUSE", "ZOMATO_WH"),
        database=os.getenv("SNOWFLAKE_DATABASE", "ZOMATO"),
        schema=os.getenv("SNOWFLAKE_SCHEMA", "AI"),
    )
    # Key-pair auth if a private key path is set, otherwise password.
    key_path = os.getenv("SNOWFLAKE_PRIVATE_KEY_PATH")
    if key_path:
        params.update(authenticator="SNOWFLAKE_JWT",
                      private_key_file=os.path.expanduser(key_path))
    else:
        params["password"] = os.getenv("SNOWFLAKE_PASSWORD")
    return snowflake.connector.connect(**params)

def create_output_table(cursor):
    cursor.execute("CREATE SCHEMA IF NOT EXISTS ZOMATO.AI")
    cursor.execute("""
        CREATE TABLE IF NOT EXISTS ZOMATO.AI.REVIEW_ENRICHED (
            REVIEW_ID STRING,
            SENTIMENT_LABEL STRING,
            SENTIMENT_SCORE FLOAT,
            TOPIC STRING,
            KEY_ISSUE STRING,
            MODEL STRING,
            ENRICHED_AT TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP()
        )
    """)

def get_reviews_to_enrich(cursor):
    cursor.execute(f"""
        SELECT REVIEW_ID, COMMENT
        FROM ZOMATO.RAW.REVIEWS
        WHERE REVIEW_ID NOT IN (SELECT REVIEW_ID FROM ZOMATO.AI.REVIEW_ENRICHED)
        LIMIT {SAMPLE_N}
    """)
    return cursor.fetchall()

def get_client():
    global client
    if client is None:
        api_key = os.getenv("ANTHROPIC_API_KEY")
        if not api_key:
            raise ValueError("ANTHROPIC_API_KEY is not set")
        client = Anthropic(api_key=api_key)
    return client


def classify_review(comment):
    response = get_client().messages.create(
        model=MODEL,
        max_tokens=256,
        system=SYSTEM_PROMPT,
        messages=[{"role": "user", "content": comment}],
        tools=[{
            "name": CLASSIFICATION_TOOL,
            "description": "Return the sentiment and topic classification for a customer review.",
            "input_schema": {
                "type": "object",
                "properties": {
                    "sentiment_label": {
                        "type": "string",
                        "enum": ["positive", "negative", "neutral"],
                    },
                    "sentiment_score": {
                        "type": "number",
                        "minimum": -1,
                        "maximum": 1,
                    },
                    "topic": {"type": "string", "enum": TOPICS},
                    "key_issue": {"type": ["string", "null"]},
                },
                "required": [
                    "sentiment_label",
                    "sentiment_score",
                    "topic",
                    "key_issue",
                ],
            },
        }],
        tool_choice={"type": "tool", "name": CLASSIFICATION_TOOL},
    )
    for block in response.content:
        if block.type == "tool_use" and block.name == CLASSIFICATION_TOOL:
            return block.input
    raise ValueError(
        f"Claude did not return a {CLASSIFICATION_TOOL} result "
        f"(stop reason: {response.stop_reason})"
    )

def save_results(cursor, results):
    """Insert all the enriched rows into Snowflake in one go."""
    print(f"Saving {len(results)} enriched reviews to Snowflake...")
    cursor.executemany(
        """
        INSERT INTO ZOMATO.AI.REVIEW_ENRICHED
            (review_id, sentiment_label, sentiment_score, topic, key_issue, model)
        VALUES (%s, %s, %s, %s, %s, %s)
        """,
        results,
    )
 

def main():
    conn = get_connection()
    cursor = conn.cursor()
    create_output_table(cursor)
    reviews = get_reviews_to_enrich(cursor)

    if len(reviews) == 0:
        print("No new reviews to enrich.")
        return

    print(f"Enriching {len(reviews)} reviews...")

    results = []
    for review_id, comment in reviews:
        print(f"Classifying review {review_id}: {comment}")
        try:
            labels = classify_review(comment)
            print(f"Labels for review {review_id}: {labels}")
            results.append((
                review_id,
                labels["sentiment_label"],
                labels["sentiment_score"],
                labels["topic"],
                labels["key_issue"],
                MODEL
            ))
        except Exception as e:
            print(f"Error occurred while classifying review {review_id}: {e}")

    if not results:
        raise RuntimeError("No reviews were classified; nothing was saved to Snowflake.")

    save_results(cursor, results)
    print(f"Saved {len(results)} enriched reviews to Snowflake.")
    conn.commit()
    cursor.close()
    conn.close()

if __name__ == "__main__":
    main()