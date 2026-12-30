#!/usr/bin/env python3
"""One task request (JSON) -> the variable files of the two task stages.

usage: request_to_tfvars.py <request.json> <output dir>
writes <output dir>/base.tfvars.json and <output dir>/workload.tfvars.json,
prints the task name.

Request (the GCP edition's request, reduced to what AWS needs):
{
  "task":      {"name": "task01", "display_name": "수요 예측"},
  "members":   ["user01@example.com", "user02@example.com"],
  "image":     "2027.01-1",
  "resources": {"cpu": 2, "memory_gib": 8, "disk_gib": 50},
  "running":   true,
  "data":      {"shared_read_buckets": ["sbxaws01-shared-data-123456789012"]}
}
"""
import json
import re
import sys
from pathlib import Path

TASK_NAME = re.compile(r"^[a-z][a-z0-9]{1,19}$")
LOGIN_NAME = re.compile(r"^[a-z][a-z0-9._-]{0,30}$")
BUCKET_NAME = re.compile(r"^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$")
EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
ALLOWED_TOP = {"task", "members", "image", "resources", "running", "data"}
LIMITS = {"cpu": (1, 64), "memory_gib": (2, 512), "disk_gib": (10, 2000)}
DEFAULTS = {"cpu": 2, "memory_gib": 8, "disk_gib": 50}


class RequestError(ValueError):
    pass


def login_name(email: str) -> str:
    """Jupyter login name of a member: the e-mail's part before "@", lower case."""
    if not isinstance(email, str) or not EMAIL.match(email):
        raise RequestError(f"members: not an e-mail address: {email!r}")
    name = email.split("@", 1)[0].lower()
    if not LOGIN_NAME.match(name):
        raise RequestError(f"members: {email!r} gives the login name {name!r}; "
                           "use lower-case letters, digits, '.', '_' or '-'")
    return name


def convert(request: dict) -> tuple[dict, dict]:
    """(base variables, workload variables). Raises RequestError with the reason."""
    if not isinstance(request, dict):
        raise RequestError("the request must be a JSON object")
    unknown = set(request) - ALLOWED_TOP
    if unknown:
        raise RequestError(f"unknown keys: {', '.join(sorted(unknown))}")

    task = request.get("task") or {}
    name = task.get("name", "")
    if not isinstance(name, str) or not TASK_NAME.match(name):
        raise RequestError("task.name: lower-case letter first, then letters or digits, 2 to 20 characters")

    emails = request.get("members") or []
    if not isinstance(emails, list) or not emails:
        raise RequestError("members: at least one e-mail address")
    names = [login_name(email) for email in emails]
    duplicates = sorted({item for item in names if names.count(item) > 1})
    if duplicates:
        raise RequestError(f"members: the same login name twice: {', '.join(duplicates)}")

    image = request.get("image", "")
    if not isinstance(image, str) or not image or any(char.isspace() for char in image):
        raise RequestError("image: an image tag of the platform repository or a full image URI")

    resources = {**DEFAULTS, **(request.get("resources") or {})}
    for key, (low, high) in LIMITS.items():
        value = resources[key]
        if isinstance(value, bool) or not isinstance(value, int) or not low <= value <= high:
            raise RequestError(f"resources.{key}: a whole number from {low} to {high}")
    extra = set(resources) - set(LIMITS)
    if extra:
        raise RequestError(f"resources: unknown keys: {', '.join(sorted(extra))}")

    running = request.get("running", True)
    if not isinstance(running, bool):
        raise RequestError("running: true or false")

    buckets = (request.get("data") or {}).get("shared_read_buckets", [])
    if not isinstance(buckets, list) or not all(isinstance(item, str) and BUCKET_NAME.match(item) for item in buckets):
        raise RequestError("data.shared_read_buckets: a list of bucket names")

    base = {"task_name": name, "shared_read_buckets": sorted(set(buckets))}
    workload = {
        "task_name": name,
        "display_name": str(task.get("display_name", "")),
        "members": sorted(names),
        "image": image,
        "cpu": resources["cpu"],
        "memory_gib": resources["memory_gib"],
        "disk_gib": resources["disk_gib"],
        "running": running,
    }
    return base, workload


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    try:
        request = json.loads(Path(argv[1]).read_text(encoding="utf-8"))
        base, workload = convert(request)
    except (OSError, json.JSONDecodeError, RequestError) as error:
        print(f"request rejected: {error}", file=sys.stderr)
        return 1
    out = Path(argv[2])
    out.mkdir(parents=True, exist_ok=True)
    (out / "base.tfvars.json").write_text(json.dumps(base, indent=2), encoding="utf-8")
    (out / "workload.tfvars.json").write_text(json.dumps(workload, indent=2, ensure_ascii=False), encoding="utf-8")
    print(base["task_name"])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
