# Incident: Jerney posts never load, backend healthy but unreachable (2026-12-25)

**Type:** drill (Phase 10, incident 2)
**Severity:** critical (the page loads, but posts don't)
**Status:** resolved

## Summary

The `jerney-backend` Service on `jerney-dev` was changed on purpose to select pods labelled `jerney-backend-v2`. No pod has
that label, so every API request timed out while the backend pods stayed healthy. **No alert fired.** On-call saw it by
opening the app, and fixed it by letting Argo CD restore the Service from Git.

## Impact

- Users: the page loaded, but posts never did. No data was lost.
- Duration: 28 min 30 s. The drill was planned for up to 20 minutes and extended so that on-call could make the fix.
- SLO: availability over the 24 h window fell to 89.1% (target 99%), with incident 1 included. The window held only a few
  hours of data. Over a full day, this outage alone is about twice the 14.4-minute budget.
- The request and latency SLOs stayed at 100%. They come from the backend's own metrics, and the backend never saw the
  failed requests.

## Timeline (UTC)

| Time | Event |
| --- | --- |
| before 11:20:44 | App synced to the latest `main`, then self-heal paused (the lesson from incident 1) |
| 11:20:44 | Fault introduced: Service selector changed to `app: jerney-backend-v2`. Endpoints empty, pods still 2 of 2 |
| 11:21:06 | First failed `/api/ready` probe |
| 11:21:51 | Prometheus has no backend targets left to scrape |
| 11:24:41 | On-call reports that the page keeps spinning |
| 11:30:08-11:30:57 | Hermes is asked for the cause, and finds it |
| 11:49:13 | On-call has turned self-heal back on. Argo CD starts to sync the Service |
| 11:49:14 | Service restored |
| 11:49:40 | Probe passing again |

- **Time to detect:** no alert. On-call saw it after about 4 minutes, but only because they had been told to look.
- **Time to diagnose** (Hermes, question to answer): 49 s.
- **Time to recover** (fault to healthy): 28 min 30 s.

## Root cause

A Service finds its pods by label. The selector was edited in the cluster and no longer matched the pods, so the Service
had no endpoints. Git was right the whole time. Self-heal normally undoes such an edit, but it was paused for the drill.

## Detection

Nothing reached Telegram. `JerneyBackendDown`, `JerneyBackendPodNotReady` and `JerneyBackendCrashLooping` watch the pods,
which were healthy. `JerneyFrontendProbeFailed` watches `/healthz`, which Nginx answers by itself. The `jerney-app` probe
did fail, 57 times in a row, but it only fed the SLO dashboard. No alert rule used it.

## Fix

On-call set `selfHeal` back to `true`. Argo CD restored the selector from Git about a second after it started. The Application
and the Service were then compared with copies saved before the drill: identical. All 7 apps were Synced and Healthy.

## Hermes's diagnosis

Asked in Telegram during the outage. It wasn't told the cause. For the cluster, it used only its view-only login.

| | Score |
| --- | --- |
| Found the right cause | yes: the selector matches no pods, and the pods are healthy |
| Evidence was real | yes: selector and pod labels, empty endpoints, Nginx timeouts, the one OutOfSync resource |
| Suggested a safe, correct fix | yes: sync the Service from Git with Argo CD. It said it had changed nothing |

It also found the alerting gap by itself, and proposed the alert added below. It suggested turning on `selfHeal` in a PR,
which isn't needed: Git already has it on.

## What went well, what didn't

- Went well: syncing to the latest commit first kept Argo CD from ending the drill early.
- Went well: the `/api/ready` probe takes the same path as a user, so it saw the failure within 22 seconds.
- Didn't: monitoring knew and told nobody.
- Didn't: several minutes went on the Grafana login during the outage. Copying the Terminal text replaced the password on
  the clipboard.

## Follow-ups

| Action | Issue | Owner |
| --- | --- | --- |
| Alert when `/api/ready` fails through the frontend for 2 minutes: `JerneyAppUnreachable` | Done in this PR | Claude Code |
| Repeat the fault after the merge to prove the alert reaches Telegram | [#127](https://github.com/AlexJelani/jerney-devsecops/issues/127) | Claude Code, with Jay's yes |
| Log in to Grafana before a drill starts | Runbook, this PR | Claude Code |
