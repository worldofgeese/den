import importlib.util
from pathlib import Path
import sys
import unittest

spec = importlib.util.spec_from_file_location(
    "retry_unacquired_runner",
    Path(__file__).with_name("retry-unacquired-runner.py"),
)
assert spec and spec.loader
retry = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = retry
spec.loader.exec_module(retry)

REPO = "worldofgeese/den"
HEAD = "a" * 40


def run(**overrides):
    value = {
        "id": 100,
        "name": "eval-targets",
        "path": ".github/workflows/eval-targets.yml",
        "event": "pull_request",
        "status": "completed",
        "conclusion": "failure",
        "run_attempt": 1,
        "ref": "refs/pull/259/merge",
        "head_branch": "dependabot/example",
        "head_sha": HEAD,
        "created_at": "2026-12-23T20:29:39Z",
        "pull_requests": [{"number": 259}],
    }
    value.update(overrides)
    return value


def job(name="den/eval-M-02877", **overrides):
    value = {
        "name": name,
        "conclusion": "cancelled",
        "runner_id": 0,
        "runner_name": "",
        "steps": [],
    }
    value.update(overrides)
    return value


def pr(**overrides):
    value = {
        "number": 259,
        "state": "open",
        "head": {
            "sha": HEAD,
            "ref": "dependabot/example",
            "repo": {"full_name": REPO},
        },
    }
    value.update(overrides)
    return value


class ParseRunIdTests(unittest.TestCase):
    def test_accepts_positive_integer_text(self):
        self.assertEqual(retry.parse_run_id("51431113081"), 51431113081)
        self.assertEqual(retry.parse_run_id(" 42 "), 42)

    def test_rejects_non_numeric_or_non_positive_values(self):
        for raw in ("", "abc", "12a", "1.5", "0", "-1", "+1", "1_000", "../1"):
            with self.subTest(raw=raw), self.assertRaises(ValueError):
                retry.parse_run_id(raw)


class ValidateRunTests(unittest.TestCase):
    def test_accepts_completed_failed_eval_targets_run(self):
        for conclusion in ("failure", "cancelled", "timed_out"):
            with self.subTest(conclusion=conclusion):
                verdict = retry.validate_run(run(conclusion=conclusion), 100)
                self.assertTrue(verdict.rerun)

    def test_rejects_other_workflow_or_path(self):
        self.assertFalse(retry.validate_run(run(name="other"), 100).rerun)
        self.assertFalse(
            retry.validate_run(run(path=".github/workflows/other.yml"), 100).rerun
        )

    def test_rejects_wrong_id_run_state_and_conclusion(self):
        self.assertEqual(
            retry.validate_run(run(), 101).reason,
            "run-id-mismatch",
        )
        self.assertEqual(
            retry.validate_run(run(status="queued"), 100).reason,
            "run-not-completed",
        )
        for conclusion in ("success", "skipped", "startup_failure", None):
            with self.subTest(conclusion=conclusion):
                verdict = retry.validate_run(run(conclusion=conclusion), 100)
                self.assertFalse(verdict.rerun)
                self.assertEqual(verdict.reason, "conclusion-not-retryable")


class AttemptTests(unittest.TestCase):
    def test_caps_total_attempts(self):
        self.assertTrue(retry.check_attempt(run(run_attempt=9), 10).rerun)
        self.assertEqual(
            retry.check_attempt(run(run_attempt=10), 10).reason,
            "attempt-cap-reached",
        )
        self.assertEqual(
            retry.check_attempt(run(run_attempt=11), 10).reason,
            "attempt-cap-reached",
        )

    def test_rejects_invalid_attempt_values(self):
        self.assertFalse(retry.check_attempt(run(run_attempt=0), 10).rerun)
        self.assertFalse(retry.check_attempt(run(run_attempt=None), 10).rerun)


class JobDecisionTests(unittest.TestCase):
    def test_accepts_only_unacquired_cancelled_or_failed_jobs(self):
        jobs = [
            job("den/eval-paphos", conclusion="success", runner_id=11, runner_name="runner"),
            job("den/eval-M-02877", conclusion="cancelled"),
        ]
        verdict = retry.check_jobs(jobs)
        self.assertTrue(verdict.rerun)
        self.assertEqual(verdict.details["jobs"], ["den/eval-M-02877"])

        jobs[1]["conclusion"] = "failure"
        self.assertTrue(retry.check_jobs(jobs).rerun)

    def test_skips_when_no_job_failed(self):
        jobs = [
            job("a", conclusion="success", runner_id=1, runner_name="runner"),
            job("b", conclusion="skipped", runner_id=None, runner_name=None, steps=[]),
        ]
        self.assertEqual(retry.check_jobs(jobs).reason, "no-failed-jobs")

    def test_skips_when_any_relevant_job_executed_or_was_not_unacquired(self):
        cases = [
            job(conclusion="failure", runner_id=7, runner_name="runner", steps=[{}]),
            job(conclusion="cancelled", runner_id=0, runner_name="macos-15", steps=[]),
            job(conclusion="cancelled", runner_id=0, runner_name="", steps=[{"name": "x"}]),
            job(conclusion="cancelled", runner_id=None, runner_name=None, steps=[]),
            job(conclusion="timed_out", runner_id=0, runner_name="", steps=[]),
            job(conclusion=None, runner_id=0, runner_name="", steps=[]),
        ]
        for bad_job in cases:
            with self.subTest(bad_job=bad_job):
                verdict = retry.check_jobs([job(name="ok"), bad_job])
                self.assertFalse(verdict.rerun)
                self.assertEqual(verdict.reason, "job-executed-or-not-unacquired")


class ContextTests(unittest.TestCase):
    def test_extracts_pr_and_ref_concurrency_keys(self):
        self.assertEqual(
            retry.concurrency_context(run()).details["key"],
            "pr:259",
        )
        push = run(event="push", ref="refs/heads/main", pull_requests=[])
        self.assertEqual(
            retry.concurrency_context(push).details["key"],
            "ref:refs/heads/main",
        )

    def test_uses_head_branch_when_api_ref_is_null(self):
        push = run(
            event="push",
            ref=None,
            head_branch="main",
            pull_requests=[],
        )
        verdict = retry.concurrency_context(push)
        self.assertTrue(verdict.rerun)
        self.assertEqual(verdict.details["key"], "ref:refs/heads/main")
        dispatch = run(
            event="workflow_dispatch",
            ref=None,
            head_branch="main",
            pull_requests=[],
        )
        self.assertEqual(
            retry.concurrency_context(dispatch).details["key"],
            "ref:refs/heads/main",
        )

    def test_rejects_missing_pr_ref_or_unsupported_event(self):
        self.assertFalse(
            retry.concurrency_context(run(pull_requests=[])).rerun
        )
        self.assertFalse(
            retry.concurrency_context(
                run(event="push", ref=None, head_branch=None, pull_requests=[])
            ).rerun
        )
        self.assertFalse(retry.concurrency_context(run(event="schedule")).rerun)


class FreshnessTests(unittest.TestCase):
    def test_accepts_open_same_repo_pr_at_run_head(self):
        self.assertTrue(retry.check_freshness(run(), pr(), None, REPO).rerun)

    def test_rejects_closed_fork_missing_or_moved_pr(self):
        self.assertEqual(
            retry.check_freshness(run(), pr(state="closed"), None, REPO).reason,
            "pull-request-not-open",
        )
        fork = pr(
            head={
                "sha": HEAD,
                "ref": "dependabot/example",
                "repo": {"full_name": "someone/den"},
            }
        )
        self.assertEqual(
            retry.check_freshness(run(), fork, None, REPO).reason,
            "pull-request-head-not-same-repo",
        )
        missing_repo = pr(
            head={"sha": HEAD, "ref": "dependabot/example", "repo": None}
        )
        self.assertFalse(
            retry.check_freshness(run(), missing_repo, None, REPO).rerun
        )
        moved = pr(
            head={
                "sha": "b" * 40,
                "ref": "dependabot/example",
                "repo": {"full_name": REPO},
            }
        )
        self.assertEqual(
            retry.check_freshness(run(), moved, None, REPO).reason,
            "pull-request-head-moved",
        )
        self.assertEqual(
            retry.check_freshness(run(), None, None, REPO).reason,
            "pull-request-not-found",
        )

    def test_push_and_dispatch_require_branch_tip_at_run_head(self):
        push = run(event="push", ref="refs/heads/main", pull_requests=[])
        self.assertTrue(retry.check_freshness(push, None, HEAD, REPO).rerun)
        push_null_ref = run(
            event="push",
            ref=None,
            head_branch="main",
            pull_requests=[],
        )
        self.assertTrue(
            retry.check_freshness(push_null_ref, None, HEAD, REPO).rerun
        )
        self.assertEqual(
            retry.check_freshness(push, None, "b" * 40, REPO).reason,
            "branch-tip-moved",
        )
        self.assertEqual(
            retry.check_freshness(push, None, None, REPO).reason,
            "branch-tip-unavailable",
        )
        dispatch = run(
            event="workflow_dispatch",
            ref="refs/heads/main",
            pull_requests=[],
        )
        self.assertTrue(retry.check_freshness(dispatch, None, HEAD, REPO).rerun)


class NewerRunTests(unittest.TestCase):
    def test_skips_when_newer_run_uses_same_pr_or_ref(self):
        target = run(id=100)
        newer_pr = run(
            id=200,
            created_at="2026-12-23T20:30:00Z",
            pull_requests=[{"number": 259}],
        )
        verdict = retry.has_newer_conflict(target, "pr:259", [target, newer_pr])
        self.assertFalse(verdict.rerun)
        self.assertEqual(verdict.reason, "newer-eval-targets-run-exists")

        push = run(
            id=100,
            event="push",
            ref="refs/heads/main",
            pull_requests=[],
        )
        newer_push = run(
            id=201,
            event="push",
            ref="refs/heads/main",
            pull_requests=[],
            created_at="2026-12-23T20:30:00Z",
        )
        self.assertFalse(
            retry.has_newer_conflict(push, "ref:refs/heads/main", [newer_push]).rerun
        )
        newer_null_ref_push = run(
            id=202,
            event="push",
            ref=None,
            head_branch="main",
            pull_requests=[],
            created_at="2026-12-23T20:30:00Z",
        )
        self.assertFalse(
            retry.has_newer_conflict(
                push, "ref:refs/heads/main", [newer_null_ref_push]
            ).rerun
        )

    def test_ignores_older_other_pr_future_tie_and_same_run(self):
        target = run(id=100)
        older = run(id=99, created_at="2026-12-23T20:29:38Z")
        other_pr = run(
            id=201,
            created_at="2026-12-23T20:31:00Z",
            pull_requests=[{"number": 260}],
        )
        self.assertTrue(
            retry.has_newer_conflict(
                target,
                "pr:259",
                [target, older, other_pr],
            ).rerun
        )
        same_time_higher_id = run(
            id=202,
            created_at=target["created_at"],
            pull_requests=[{"number": 259}],
        )
        self.assertFalse(
            retry.has_newer_conflict(
                target,
                "pr:259",
                [target, same_time_higher_id],
            ).rerun
        )


class EvaluateTests(unittest.TestCase):
    def test_reruns_only_when_all_checks_pass(self):
        verdict = retry.evaluate(
            run(),
            [
                job("den/eval-paphos", conclusion="success", runner_id=1, runner_name="r"),
                job(),
            ],
            repo=REPO,
            pr=pr(),
            branch_sha=None,
            other_runs=[run()],
            expected_run_id=100,
        )
        self.assertTrue(verdict.rerun)
        self.assertEqual(verdict.reason, "rerun-unacquired-runner")

    def test_skips_executed_failure_even_if_pr_is_current(self):
        verdict = retry.evaluate(
            run(),
            [job(conclusion="failure", runner_id=4, runner_name="runner", steps=[{}])],
            repo=REPO,
            pr=pr(),
        )
        self.assertFalse(verdict.rerun)
        self.assertEqual(verdict.reason, "job-executed-or-not-unacquired")

    def test_skips_stale_or_capped_run(self):
        stale = retry.evaluate(
            run(),
            [job()],
            repo=REPO,
            pr=pr(
                head={
                    "sha": "b" * 40,
                    "ref": "dependabot/example",
                    "repo": {"full_name": REPO},
                }
            ),
        )
        self.assertEqual(stale.reason, "pull-request-head-moved")
        capped = retry.evaluate(
            run(run_attempt=10),
            [job()],
            repo=REPO,
            pr=pr(),
        )
        self.assertEqual(capped.reason, "attempt-cap-reached")


if __name__ == "__main__":
    unittest.main()
