"""Event-driven processor (AWS Lambda triggered by S3 ObjectCreated).

When a photo lands in the private bucket this function:
  1. reads the object's metadata (size, content type),
  2. marks the photo as "processed" in DynamoDB,
  3. sends a server-side "photo_processed" event to Google Analytics 4 using the
     Measurement Protocol. The GA4 API secret is read from AWS Secrets Manager,
     never from code or plain environment variables.
"""
import json
import os
import time
import urllib.parse
import urllib.request
import uuid

import boto3

REGION = os.environ.get("AWS_REGION", "eu-north-1")
TABLE_NAME = os.environ.get("TABLE_NAME", "")
SECRET_ARN = os.environ.get("GA_SECRET_ARN", "")
GA_MEASUREMENT_ID = os.environ.get("GA_MEASUREMENT_ID", "")

_s3 = boto3.client("s3", region_name=REGION)
_table = boto3.resource("dynamodb", region_name=REGION).Table(TABLE_NAME) if TABLE_NAME else None
_secrets = boto3.client("secretsmanager", region_name=REGION)
_ga_secret_cache = None


def parse_key(key):
    """uploads/<userId>/<photoId>/<filename> -> (userId, photoId)."""
    parts = key.split("/")
    if len(parts) < 4 or parts[0] != "uploads":
        raise ValueError(f"Unexpected key: {key}")
    return parts[1], parts[2]


def ga_api_secret():
    global _ga_secret_cache
    if _ga_secret_cache is None:
        try:
            value = _secrets.get_secret_value(SecretId=SECRET_ARN)["SecretString"]
        except Exception as exc:  # secret not set yet -> skip analytics, keep working
            print(f"GA secret not available: {exc}")
            value = ""
        _ga_secret_cache = value.strip()
    return _ga_secret_cache


def send_ga_event(params):
    secret = ga_api_secret()
    if not secret or not GA_MEASUREMENT_ID or secret == "CHANGE_ME":
        print("GA4 Measurement Protocol not configured, skipping")
        return
    query = urllib.parse.urlencode({"measurement_id": GA_MEASUREMENT_ID, "api_secret": secret})
    payload = {
        "client_id": f"server.{uuid.uuid4()}",
        "events": [{"name": "photo_processed", "params": params}],
    }
    req = urllib.request.Request(
        f"https://www.google-analytics.com/mp/collect?{query}",
        data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=5) as resp:
        print(f"GA4 response: {resp.status}")


def lambda_handler(event, context):
    for record in event.get("Records", []):
        bucket = record["s3"]["bucket"]["name"]
        key = urllib.parse.unquote_plus(record["s3"]["object"]["key"])
        user_id, photo_id = parse_key(key)

        head = _s3.head_object(Bucket=bucket, Key=key)
        size = head["ContentLength"]

        _table.update_item(
            Key={"userId": user_id, "photoId": photo_id},
            UpdateExpression="SET #s = :s, sizeBytes = :b, processedAt = :t",
            ExpressionAttributeNames={"#s": "status"},
            ExpressionAttributeValues={":s": "processed", ":b": size, ":t": int(time.time())},
        )
        print(f"Processed {key} ({size} bytes)")

        try:
            send_ga_event({"size_kb": round(size / 1024), "content_type": head.get("ContentType", "")})
        except Exception as exc:  # analytics must never break processing
            print(f"GA4 send failed: {exc}")

    return {"ok": True}
