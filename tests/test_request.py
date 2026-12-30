"""Request validation and the wiring between scripts, stages and the Hub template.
Run: python3 -m unittest discover -s tests   (no AWS, no Terraform needed)"""
import importlib.util
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("request_to_tfvars", ROOT / "02.deploy/request_to_tfvars.py")
r = importlib.util.module_from_spec(spec)
spec.loader.exec_module(r)

STAGES = ["01.infra/10-network", "01.infra/20-eks", "01.infra/30-platform", "02.deploy/10-base", "02.deploy/20-workload"]


def request(**changes):
    base = {"task": {"name": "task01", "display_name": "시험"}, "members": ["User01@example.com", "user02@example.com"],
            "image": "2027.01-1", "resources": {"cpu": 2, "memory_gib": 8, "disk_gib": 50}, "running": True,
            "data": {"shared_read_buckets": ["shared-b", "shared-a"]}}
    base.update(changes)
    return base


def declared(stage):
    return set(re.findall(r'^variable "([a-z_]+)"', (ROOT / stage / "variables.tf").read_text(), re.M))


class RequestTests(unittest.TestCase):
    def test_a_request_becomes_the_two_variable_files(self):
        base, workload = r.convert(request())
        self.assertEqual(base, {"task_name": "task01", "shared_read_buckets": ["shared-a", "shared-b"]})
        self.assertEqual(workload["members"], ["user01", "user02"])       # e-mail prefix, lower case
        self.assertEqual((workload["cpu"], workload["memory_gib"], workload["disk_gib"], workload["running"]), (2, 8, 50, True))

    def test_defaults(self):
        base, workload = r.convert({"task": {"name": "ab"}, "members": ["a@b.co"], "image": "v1"})
        self.assertEqual((workload["cpu"], workload["memory_gib"], workload["disk_gib"], workload["running"]), (2, 8, 50, True))
        self.assertEqual(base["shared_read_buckets"], [])

    def test_rejected_requests_say_why(self):
        cases = [
            (request(task={"name": "Task-01"}), "task.name"),
            (request(task={"name": "a"}), "task.name"),
            (request(members=[]), "members"),
            (request(members=["not-an-email"]), "members"),
            (request(members=["a@x.com", "A@y.com"]), "same login name"),
            (request(members=["한글@x.com"]), "login name"),
            (request(image=""), "image"),
            (request(resources={"cpu": 0}), "resources.cpu"),
            (request(resources={"cpu": True}), "resources.cpu"),
            (request(resources={"gpu": 1}), "unknown keys"),
            (request(running="yes"), "running"),
            (request(data={"shared_read_buckets": ["Bad_Bucket"]}), "shared_read_buckets"),
            ({**request(), "project": {}}, "unknown keys"),
        ]
        for document, reason in cases:
            with self.subTest(reason=reason), self.assertRaisesRegex(r.RequestError, reason):
                r.convert(document)

    def test_example_requests_are_valid(self):
        for path in sorted((ROOT / "02.deploy/requests").glob("*.json")):
            with self.subTest(path=path.name):
                r.convert(json.loads(path.read_text(encoding="utf-8")))


class WiringTests(unittest.TestCase):
    def test_every_stage_takes_the_three_common_variables(self):
        # scripts/tf.sh passes these to every stage; an undeclared one fails the run.
        for stage in STAGES:
            with self.subTest(stage=stage):
                self.assertLessEqual({"prefix", "region", "state_bucket"}, declared(stage))

    def test_request_variables_are_declared_in_their_stage(self):
        base, workload = r.convert(request())
        self.assertLessEqual(set(base), declared("02.deploy/10-base"))
        self.assertLessEqual(set(workload), declared("02.deploy/20-workload"))

    def test_environment_variable_files_match_their_stage(self):
        for path in sorted((ROOT / "env").glob("*/*.tfvars")):
            keys = set(re.findall(r"^([a-z_]+)\s*=", path.read_text(), re.M))
            with self.subTest(path=path.name):
                self.assertLessEqual(keys, declared(f"01.infra/{path.stem}"))

    def test_state_keys_agree_between_writers_and_readers(self):
        text = "".join((ROOT / stage / name).read_text() for stage in STAGES for name in ("versions.tf", "main.tf"))
        read = set(re.findall(r'key = "([^"]+)"', text))
        self.assertEqual(read, {"infra/network.tfstate", "infra/eks.tfstate", "infra/platform.tfstate",
                                "tasks/${var.task_name}/base.tfstate"})
        infra = (ROOT / "jenkins/Jenkinsfile.infra").read_text()
        for key in ("infra/network.tfstate", "infra/eks.tfstate", "infra/platform.tfstate"):
            self.assertIn(key, infra)
        task = (ROOT / "scripts/task.sh").read_text()
        self.assertIn('"tasks/${TASK}/base.tfstate"', task)
        self.assertIn('"tasks/${TASK}/workload.tfstate"', task)

    def test_outputs_read_from_other_stages_exist(self):
        outputs = {stage: set(re.findall(r'^output "([a-z_]+)"', (ROOT / stage / "main.tf").read_text(), re.M)) for stage in STAGES}
        users = {
            "01.infra/20-eks": [("local.network", "01.infra/10-network")],
            "01.infra/30-platform": [("local.network", "01.infra/10-network"),
                                     ("data.terraform_remote_state.eks.outputs", "01.infra/20-eks")],
            "02.deploy/10-base": [("data.terraform_remote_state.eks.outputs", "01.infra/20-eks")],
            "02.deploy/20-workload": [("local.platform", "01.infra/30-platform"), ("local.base", "02.deploy/10-base"),
                                      ("data.terraform_remote_state.network.outputs", "01.infra/10-network"),
                                      ("data.terraform_remote_state.eks.outputs", "01.infra/20-eks")],
        }
        for stage, sources in users.items():
            text = "".join((ROOT / stage / name).read_text() for name in ("versions.tf", "main.tf"))
            for prefix, source in sources:
                used = set(re.findall(re.escape(prefix) + r"\.([a-z_]+)", text))
                with self.subTest(stage=stage, source=source):
                    self.assertTrue(used, prefix)
                    self.assertLessEqual(used, outputs[source])

    def test_hub_template_has_only_the_two_placeholders(self):
        text = (ROOT / "02.deploy/20-workload/templates/jupyterhub_config.py.tftpl").read_text()
        self.assertEqual(set(re.findall(r"\$\{([^}]*)\}", text)), {"task", "members_json"})
        self.assertNotIn("%{", text)
        rendered = text.replace("${task}", "task01").replace("${members_json}", json.dumps(["user01"]))
        compile(rendered, "jupyterhub_config.py", "exec")   # valid Python once rendered


if __name__ == "__main__":
    unittest.main()
