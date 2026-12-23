#!/usr/bin/env python3
"""Retry eval-targets runs that never acquired a GitHub-hosted runner.

The eval-targets matrix includes a macOS job. GitHub sometimes leaves that
job queued with runner_id 0 and no steps until the job is cancelled. This
script reruns a completed eval-targets run only when every non-success job
never started on a runner, and only while the run is still current for its
pull request or branch. It never reruns a job that executed and failed.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass, field
from datetime import datetime
import json
import os
import re
import subprocess
import sys
from typing import Any, Iterable
from urllib.parse import quote

WORKFLOW_NAME = "eval-targets"
WORKFLOW_PATH = ".github/workflows/eval-targets.yml"
RETRYABLE_CONCLUSIONS = frozenset({"failure", "cancelled", "timed_out"})
UNACQUIRED_JOB_CONCLUSIONS = frozenset({"cancelled", "failure"})
SUCCESS_OR_SKIPPED = frozenset({"success", "skipped"})
DEFAULT_MAX_ATTEMPTS = 10
SWEEP_LIMIT = 30
BRANCH_EVENTS = frozenset({"push", "workflow_dispatch"})


@dataclass(frozen=True)
class Verdict:
    rerun: bool
    reason: str
    details: dict[str, Any] = field(default_factory=dict)


def skip(reason: str, **details: Any) -> Verdict:
    return Verdict(False, reason, details)


def ok(reason: str, **details: Any) -> Verdict:
    return Verdict(True, reason, details)


def log(event: str, **fields: Any) -> None:
    record = {"event": event, **fields}
    print(json.dumps(record, sort_keys=True, separators=(",", ":")))


def parse_run_id(raw: str) -> int:
    text = raw.strip()
    if not re.fullmatch(r"[0-9]+", text):
        raise ValueError("run_id must be a positive integer")
    value = int(text)
    if value <= 0:
        raise ValueError("run_id must be a positive integer")
    return value


def validate_run(run: dict[str, Any], expected_run_id: int | None = None) -> Verdict:
    if expected_run_id is not None and run.get("id") != expected_run_id:
        return skip(
            "run-id-mismatch",
            expected_run_id=expected_run_id,
            actual_run_id=run.get("id"),
        )
    if run.get("name") != WORKFLOW_NAME:
        return skip("not-eval-targets", workflow=run.get("name"))
    path = run.get("path")
    if path is not None and path != WORKFLOW_PATH:
        return skip("not-eval-targets-workflow-path", path=path)
    if run.get("status") != "completed":
        return skip("run-not-completed", status=run.get("status"))
    conclusion = run.get("conclusion")
    if conclusion not in RETRYABLE_CONCLUSIONS:
        return skip("conclusion-not-retryable", conclusion=conclusion)
    return ok("run-eligible", conclusion=conclusion)


def check_attempt(run: dict[str, Any], max_attempts: int = DEFAULT_MAX_ATTEMPTS) -> Verdict:
    if max_attempts < 1:
        raise ValueError("max_attempts must be at least 1")
    attempt = run.get("run_attempt", 1)
    if type(attempt) is not int or attempt < 1:
        return skip("invalid-run-attempt", run_attempt=attempt)
    if attempt >= max_attempts:
        return skip(
            "attempt-cap-reached",
            run_attempt=attempt,
            max_attempts=max_attempts,
        )
    return ok("attempt-below-cap", run_attempt=attempt, max_attempts=max_attempts)


def is_unacquired_job(job: dict[str, Any]) -> bool:
    runner_id = job.get("runner_id")
    runner_name = job.get("runner_name")
    steps = job.get("steps")
    return (
        job.get("conclusion") in UNACQUIRED_JOB_CONCLUSIONS
        and type(runner_id) is int
        and runner_id == 0
        and runner_name in (None, "")
        and steps == []
    )


def check_jobs(jobs: list[dict[str, Any]]) -> Verdict:
    if not jobs:
        return skip("no-jobs")
    relevant = [
        job for job in jobs if job.get("conclusion") not in SUCCESS_OR_SKIPPED
    ]
    if not relevant:
        return skip("no-failed-jobs", job_count=len(jobs))
    bad = [job for job in relevant if not is_unacquired_job(job)]
    if bad:
        return skip(
            "job-executed-or-not-unacquired",
            job_count=len(jobs),
            relevant_job_count=len(relevant),
            bad_jobs=[job.get("name") for job in bad],
        )
    names = [job.get("name") for job in relevant]
    return ok("all-failed-jobs-unacquired", jobs=names)


def branch_ref(run: dict[str, Any]) -> str | None:
    ref = run.get("ref")
    if isinstance(ref, str) and ref:
        return ref
    head_branch = run.get("head_branch")
    if isinstance(head_branch, str) and head_branch:
        if head_branch.startswith("refs/"):
            return head_branch
        return f"refs/heads/{head_branch}"
    return None


def concurrency_context(run: dict[str, Any]) -> Verdict:
    event = run.get("event")
    if event == "pull_request":
        numbers = [
            pr.get("number")
            for pr in (run.get("pull_requests") or [])
            if isinstance(pr, dict)
            and type(pr.get("number")) is int
            and pr.get("number") > 0
        ]
        if not numbers:
            return skip("pr-number-missing")
        number = numbers[0]
        return ok(
            "pull-request-concurrency",
            key=f"pr:{number}",
            pr_number=number,
        )
    if event in BRANCH_EVENTS:
        ref = branch_ref(run)
        if ref is None:
            return skip("ref-missing")
        return ok("ref-concurrency", key=f"ref:{ref}", ref=ref)
    return skip("unsupported-event", event=event)


def check_freshness(
    run: dict[str, Any],
    pr: dict[str, Any] | None,
    branch_sha: str | None,
    repo: str,
) -> Verdict:
    event = run.get("event")
    head_sha = run.get("head_sha")
    if event == "pull_request":
        if pr is None:
            return skip("pull-request-not-found")
        if pr.get("state") != "open":
            return skip("pull-request-not-open", pr_state=pr.get("state"))
        head = pr.get("head") or {}
        head_repo = head.get("repo") or {}
        full_name = head_repo.get("full_name")
        if not isinstance(full_name, str) or full_name.casefold() != repo.casefold():
            return skip(
                "pull-request-head-not-same-repo",
                head_repo=full_name,
                repo=repo,
            )
        if head.get("sha") != head_sha:
            return skip(
                "pull-request-head-moved",
                pr_head_sha=head.get("sha"),
                run_head_sha=head_sha,
            )
        run_branch = run.get("head_branch")
        pr_branch = head.get("ref")
        if run_branch and pr_branch and pr_branch != run_branch:
            return skip(
                "pull-request-branch-mismatch",
                pr_branch=pr_branch,
                run_branch=run_branch,
            )
        return ok("pull-request-current", pr_number=pr.get("number"))
    if event in BRANCH_EVENTS:
        if not branch_sha:
            return skip("branch-tip-unavailable")
        if branch_sha != head_sha:
            return skip(
                "branch-tip-moved",
                branch_tip_sha=branch_sha,
                run_head_sha=head_sha,
            )
        return ok("branch-tip-current")
    return skip("unsupported-event", event=event)


def _parse_timestamp(value: Any) -> datetime | None:
    if not isinstance(value, str) or not value:
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None


def _is_newer(other: dict[str, Any], target: dict[str, Any]) -> bool:
    other_time = _parse_timestamp(other.get("created_at"))
    target_time = _parse_timestamp(target.get("created_at"))
    if other_time is not None and target_time is not None:
        if other_time != target_time:
            return other_time > target_time
    other_id = other.get("id")
    target_id = target.get("id")
    if type(other_id) is int and type(target_id) is int:
        return other_id > target_id
    return False


def _same_concurrency_context(
    target: dict[str, Any],
    context_key: str,
    other: dict[str, Any],
) -> bool:
    if context_key.startswith("pr:"):
        target_number = int(context_key.split(":", 1)[1])
        return any(
            isinstance(pr, dict) and pr.get("number") == target_number
            for pr in (other.get("pull_requests") or [])
        )
    if context_key.startswith("ref:"):
        ref = context_key.split(":", 1)[1]
        return (
            other.get("event") in BRANCH_EVENTS
            and branch_ref(other) == ref
        )
    return False


def has_newer_conflict(
    target_run: dict[str, Any],
    context_key: str,
    other_runs: Iterable[dict[str, Any]],
) -> Verdict:
    target_id = target_run.get("id")
    for other in other_runs:
        if other.get("id") == target_id:
            continue
        name = other.get("name")
        if name is not None and name != WORKFLOW_NAME:
            continue
        if not _same_concurrency_context(target_run, context_key, other):
            continue
        if _is_newer(other, target_run):
            return skip(
                "newer-eval-targets-run-exists",
                newer_run_id=other.get("id"),
                newer_status=other.get("status"),
                newer_conclusion=other.get("conclusion"),
                concurrency_key=context_key,
            )
    return ok("no-newer-run", concurrency_key=context_key)


def evaluate(
    target_run: dict[str, Any],
    jobs: list[dict[str, Any]],
    *,
    repo: str,
    pr: dict[str, Any] | None = None,
    branch_sha: str | None = None,
    other_runs: Iterable[dict[str, Any]] = (),
    expected_run_id: int | None = None,
    max_attempts: int = DEFAULT_MAX_ATTEMPTS,
) -> Verdict:
    for verdict in (
        validate_run(target_run, expected_run_id),
        check_attempt(target_run, max_attempts),
    ):
        if not verdict.rerun:
            return verdict
    context = concurrency_context(target_run)
    if not context.rerun:
        return context
    jobs_verdict = check_jobs(jobs)
    if not jobs_verdict.rerun:
        return jobs_verdict
    freshness = check_freshness(target_run, pr, branch_sha, repo)
    if not freshness.rerun:
        return freshness
    newer = has_newer_conflict(target_run, context.details["key"], other_runs)
    if not newer.rerun:
        return newer
    return ok(
        "rerun-unacquired-runner",
        run_attempt=target_run.get("run_attempt", 1),
        concurrency_key=context.details["key"],
        jobs=jobs_verdict.details.get("jobs", []),
    )


def branch_name_for_run(run: dict[str, Any]) -> str:
    ref = branch_ref(run)
    if ref is not None and ref.startswith("refs/heads/"):
        return ref[len("refs/heads/") :]
    return ""


class GhError(RuntimeError):
    pass


class GhClient:
    def __init__(self, repo: str) -> None:
        self.repo = repo

    def _api(self, endpoint: str, method: str = "GET") -> Any:
        cmd = ["gh", "api", "--method", method, endpoint]
        try:
            proc = subprocess.run(
                cmd,
                check=True,
                capture_output=True,
                text=True,
            )
        except FileNotFoundError as exc:
            raise GhError("gh CLI not found") from exc
        except subprocess.CalledProcessError as exc:
            message = (exc.stderr or exc.stdout or "").strip()
            raise GhError(
                f"gh api failed with exit {exc.returncode}: {message}"
            ) from exc
        if not proc.stdout.strip():
            return None
        try:
            return json.loads(proc.stdout)
        except json.JSONDecodeError as exc:
            raise GhError(f"gh api returned invalid JSON: {exc}") from exc

    @staticmethod
    def _not_found(error: GhError) -> bool:
        message = str(error)
        return "HTTP 404" in message or "Not Found" in message

    def get_run(self, run_id: int) -> dict[str, Any]:
        data = self._api(f"repos/{self.repo}/actions/runs/{run_id}")
        if not isinstance(data, dict):
            raise GhError("run response is not an object")
        return data

    def list_jobs(self, run_id: int) -> list[dict[str, Any]]:
        jobs: list[dict[str, Any]] = []
        for page in range(1, 51):
            data = self._api(
                f"repos/{self.repo}/actions/runs/{run_id}/jobs"
                f"?per_page=100&page={page}"
            )
            if not isinstance(data, dict):
                raise GhError("jobs response is not an object")
            batch = data.get("jobs") or []
            jobs.extend(batch)
            total = data.get("total_count", len(jobs))
            if len(jobs) >= total or len(batch) < 100:
                break
        return jobs

    def get_pr(self, number: int) -> dict[str, Any] | None:
        try:
            data = self._api(f"repos/{self.repo}/pulls/{number}")
        except GhError as exc:
            if self._not_found(exc):
                return None
            raise
        return data if isinstance(data, dict) else None

    def get_branch_sha(self, branch: str) -> str | None:
        encoded = quote(branch, safe="")
        try:
            data = self._api(f"repos/{self.repo}/branches/{encoded}")
        except GhError as exc:
            if self._not_found(exc):
                return None
            raise
        if not isinstance(data, dict):
            return None
        commit = data.get("commit") or {}
        sha = commit.get("sha")
        return sha if isinstance(sha, str) else None

    def list_workflow_runs(self, page: int = 1, per_page: int = 50) -> list[dict[str, Any]]:
        data = self._api(
            f"repos/{self.repo}/actions/workflows/"
            f"{WORKFLOW_NAME}.yml/runs?per_page={per_page}&page={page}"
        )
        if not isinstance(data, dict):
            raise GhError("workflow runs response is not an object")
        runs = data.get("workflow_runs")
        return runs if isinstance(runs, list) else []

    def rerun_failed_jobs(self, run_id: int) -> None:
        self._api(
            f"repos/{self.repo}/actions/runs/{run_id}/rerun-failed-jobs",
            method="POST",
        )


def fetch_other_runs(
    client: GhClient,
    target_run: dict[str, Any],
    per_page: int = 100,
    max_pages: int = 10,
) -> list[dict[str, Any]]:
    runs: list[dict[str, Any]] = []
    target_time = _parse_timestamp(target_run.get("created_at"))
    for page in range(1, max_pages + 1):
        batch = client.list_workflow_runs(page=page, per_page=per_page)
        if not batch:
            break
        runs.extend(batch)
        if len(batch) < per_page:
            break
        last_time = _parse_timestamp(batch[-1].get("created_at"))
        if target_time is not None and last_time is not None and last_time < target_time:
            break
    return runs


def process_run(
    client: GhClient,
    repo: str,
    run_id: int,
    *,
    max_attempts: int = DEFAULT_MAX_ATTEMPTS,
    dry_run: bool = False,
    run: dict[str, Any] | None = None,
    other_runs: list[dict[str, Any]] | None = None,
) -> Verdict:
    if run is None:
        run = client.get_run(run_id)
    for verdict in (
        validate_run(run, run_id),
        check_attempt(run, max_attempts),
    ):
        if not verdict.rerun:
            log(
                "skip",
                run_id=run_id,
                reason=verdict.reason,
                details=verdict.details,
            )
            return verdict
    context = concurrency_context(run)
    if not context.rerun:
        log(
            "skip",
            run_id=run_id,
            reason=context.reason,
            details=context.details,
        )
        return context
    jobs = client.list_jobs(run_id)
    jobs_verdict = check_jobs(jobs)
    if not jobs_verdict.rerun:
        log(
            "skip",
            run_id=run_id,
            reason=jobs_verdict.reason,
            details=jobs_verdict.details,
        )
        return jobs_verdict

    pr: dict[str, Any] | None = None
    branch_sha: str | None = None
    if run.get("event") == "pull_request":
        pr = client.get_pr(context.details["pr_number"])
    else:
        branch = branch_name_for_run(run)
        branch_sha = client.get_branch_sha(branch) if branch else None

    if other_runs is None:
        other_runs = fetch_other_runs(client, run)

    verdict = evaluate(
        run,
        jobs,
        repo=repo,
        pr=pr,
        branch_sha=branch_sha,
        other_runs=other_runs,
        expected_run_id=run_id,
        max_attempts=max_attempts,
    )
    if not verdict.rerun:
        log(
            "skip",
            run_id=run_id,
            reason=verdict.reason,
            details=verdict.details,
        )
        return verdict
    if dry_run:
        log(
            "would-rerun",
            run_id=run_id,
            reason=verdict.reason,
            details=verdict.details,
        )
        return verdict
    client.rerun_failed_jobs(run_id)
    log(
        "rerun-requested",
        run_id=run_id,
        reason=verdict.reason,
        details=verdict.details,
    )
    return verdict


def sweep(
    client: GhClient,
    repo: str,
    *,
    max_attempts: int = DEFAULT_MAX_ATTEMPTS,
    dry_run: bool = False,
) -> int:
    runs = client.list_workflow_runs(page=1, per_page=50)
    candidates = [
        run
        for run in runs
        if run.get("name") == WORKFLOW_NAME
        and run.get("status") == "completed"
        and run.get("conclusion") in RETRYABLE_CONCLUSIONS
    ][:SWEEP_LIMIT]
    log("sweep-start", candidate_count=len(candidates), run_count=len(runs))
    errors = 0
    for candidate in candidates:
        run_id = candidate.get("id")
        if type(run_id) is not int or run_id <= 0:
            log("skip", reason="invalid-run-id-in-sweep", run_id=run_id)
            continue
        try:
            process_run(
                client,
                repo,
                run_id,
                max_attempts=max_attempts,
                dry_run=dry_run,
                run=candidate,
                other_runs=runs,
            )
        except (GhError, RuntimeError) as exc:
            errors += 1
            log("error", run_id=run_id, error=str(exc))
    log("sweep-complete", candidate_count=len(candidates), error_count=errors)
    return 1 if errors else 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Retry eval-targets runs that never acquired a runner.",
    )
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--run-id", help="Completed eval-targets run ID to inspect.")
    group.add_argument(
        "--sweep",
        action="store_true",
        help="Scan recent completed eval-targets runs.",
    )
    parser.add_argument(
        "--repo",
        default=os.environ.get("GITHUB_REPOSITORY", ""),
        help="Repository owner/name. Defaults to GITHUB_REPOSITORY.",
    )
    parser.add_argument(
        "--max-attempts",
        type=int,
        default=DEFAULT_MAX_ATTEMPTS,
        help="Maximum total run attempts before retries stop.",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Log decisions without calling rerun-failed-jobs.",
    )
    args = parser.parse_args(argv)
    if args.max_attempts < 1:
        parser.error("--max-attempts must be at least 1")
    if not args.repo:
        parser.error("--repo or GITHUB_REPOSITORY is required")
    client = GhClient(args.repo)
    try:
        if args.sweep:
            return sweep(
                client,
                args.repo,
                max_attempts=args.max_attempts,
                dry_run=args.dry_run,
            )
        try:
            run_id = parse_run_id(args.run_id)
        except ValueError as exc:
            log("invalid-run-id", raw=args.run_id, error=str(exc))
            return 2
        process_run(
            client,
            args.repo,
            run_id,
            max_attempts=args.max_attempts,
            dry_run=args.dry_run,
        )
        return 0
    except (GhError, RuntimeError) as exc:
        log("error", error=str(exc))
        return 1


if __name__ == "__main__":
    sys.exit(main())
