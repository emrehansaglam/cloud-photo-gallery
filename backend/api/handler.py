"""Photo Gallery API (AWS Lambda behind API Gateway HTTP API).

API Gateway's JWT authorizer validates the Microsoft Entra ID access token
(issuer, audience, signature, expiry) before this function is invoked, so
here we only read the already-validated claims.
"""
import json
import os
import re
import time
import uuid

import boto3
from boto3.dynamodb.conditions import Key
from botocore.config import Config

REGION = os.environ.get("AWS_REGION", "eu-north-1")
TABLE_NAME = os.environ.get("TABLE_NAME", "")
BUCKET_NAME = os.environ.get("BUCKET_NAME", "")
URL_TTL_SECONDS = 900
MAX_UPLOAD_BYTES = 10 * 1024 * 1024
ALLOWED_TYPES = {"image/jpeg", "image/png", "image/gif", "image/webp"}

_s3 = None
_table = None


def s3():
    global _s3
    if _s3 is None:
        # Regional endpoint + SigV4 so presigned URLs work from the browser (CORS).
        _s3 = boto3.client(
            "s3",
            region_name=REGION,
            endpoint_url=f"https://s3.{REGION}.amazonaws.com",
            config=Config(signature_version="s3v4"),
        )
    return _s3


def table():
    global _table
    if _table is None:
        _table = boto3.resource("dynamodb", region_name=REGION).Table(TABLE_NAME)
    return _table


def response(status, body):
    return {
        "statusCode": status,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps(body, default=str),
    }


def safe_filename(name):
    """Keep only safe characters so the S3 key stays predictable."""
    name = os.path.basename(name or "photo")
    name = re.sub(r"[^A-Za-z0-9._-]", "_", name)
    return name[:100] or "photo"


def get_claims(event):
    return (
        event.get("requestContext", {})
        .get("authorizer", {})
        .get("jwt", {})
        .get("claims", {})
    )


def list_photos(user_id):
    items = table().query(KeyConditionExpression=Key("userId").eq(user_id))["Items"]
    items.sort(key=lambda i: i.get("createdAt", 0), reverse=True)
    for item in items:
        item["url"] = s3().generate_presigned_url(
            "get_object",
            Params={"Bucket": BUCKET_NAME, "Key": item["s3Key"]},
            ExpiresIn=URL_TTL_SECONDS,
        )
    return response(200, {"photos": items})


def create_photo(user_id, user_name, body):
    content_type = body.get("contentType", "")
    if content_type not in ALLOWED_TYPES:
        return response(400, {"error": "Only JPEG, PNG, GIF or WEBP images are allowed"})
    size = int(body.get("size", 0))
    if size <= 0 or size > MAX_UPLOAD_BYTES:
        return response(400, {"error": "File must be between 1 byte and 10 MB"})

    photo_id = str(uuid.uuid4())
    filename = safe_filename(body.get("filename"))
    key = f"uploads/{user_id}/{photo_id}/{filename}"
    item = {
        "userId": user_id,
        "photoId": photo_id,
        "s3Key": key,
        "filename": filename,
        "caption": str(body.get("caption", ""))[:200],
        "contentType": content_type,
        "ownerName": user_name,
        "status": "uploading",
        "createdAt": int(time.time()),
    }
    table().put_item(Item=item)

    upload_url = s3().generate_presigned_url(
        "put_object",
        Params={"Bucket": BUCKET_NAME, "Key": key, "ContentType": content_type},
        ExpiresIn=URL_TTL_SECONDS,
    )
    return response(201, {"photo": item, "uploadUrl": upload_url})


def delete_photo(user_id, photo_id):
    result = table().get_item(Key={"userId": user_id, "photoId": photo_id})
    item = result.get("Item")
    if not item:
        return response(404, {"error": "Photo not found"})
    s3().delete_object(Bucket=BUCKET_NAME, Key=item["s3Key"])
    table().delete_item(Key={"userId": user_id, "photoId": photo_id})
    return response(200, {"deleted": photo_id})


def lambda_handler(event, context):
    route = event.get("routeKey", "")
    if route == "GET /health":
        return response(200, {"status": "ok"})

    claims = get_claims(event)
    user_id = claims.get("oid") or claims.get("sub")
    if not user_id:
        return response(401, {"error": "Unauthorized"})
    user_name = claims.get("name", "")

    try:
        if route == "GET /photos":
            return list_photos(user_id)
        if route == "POST /photos":
            body = json.loads(event.get("body") or "{}")
            return create_photo(user_id, user_name, body)
        if route == "DELETE /photos/{photoId}":
            return delete_photo(user_id, event["pathParameters"]["photoId"])
    except (ValueError, KeyError) as exc:
        return response(400, {"error": f"Bad request: {exc}"})

    return response(404, {"error": "Not found"})
