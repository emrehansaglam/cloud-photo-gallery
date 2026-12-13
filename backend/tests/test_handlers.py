import importlib.util
import os
import pathlib

os.environ.setdefault("AWS_DEFAULT_REGION", "eu-north-1")
os.environ.setdefault("AWS_REGION", "eu-north-1")

ROOT = pathlib.Path(__file__).resolve().parents[1]


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


api = load("api_handler", ROOT / "api" / "handler.py")
processor = load("processor_handler", ROOT / "processor" / "handler.py")


def test_safe_filename_strips_paths_and_symbols():
    assert api.safe_filename("../../etc/passwd") == "passwd"
    assert api.safe_filename("my photo (1).jpg") == "my_photo__1_.jpg"
    assert api.safe_filename("") == "photo"


def test_health_needs_no_auth():
    result = api.lambda_handler({"routeKey": "GET /health"}, None)
    assert result["statusCode"] == 200


def test_missing_claims_is_unauthorized():
    result = api.lambda_handler({"routeKey": "GET /photos"}, None)
    assert result["statusCode"] == 401


def test_rejects_non_image_upload():
    event = {
        "routeKey": "POST /photos",
        "body": '{"filename": "a.exe", "contentType": "application/x-msdownload", "size": 10}',
        "requestContext": {"authorizer": {"jwt": {"claims": {"oid": "user-1"}}}},
    }
    assert api.lambda_handler(event, None)["statusCode"] == 400


def test_parse_key():
    assert processor.parse_key("uploads/u1/p1/cat.jpg") == ("u1", "p1")
