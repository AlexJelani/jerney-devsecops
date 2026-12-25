# Incident: <what users saw> (<YYYY-MM-DD>)

**Type:** drill (Phase 10, incident N) or real
**Severity:** critical (users can't use the app) / warning (degraded) / info
**Status:** resolved / open

## Summary

Two or three sentences: what broke, who was affected, how it was fixed.

## Impact

- Users:
- Duration:
- SLO: availability over 24 h before and after, and error budget spent

## Timeline (UTC)

| Time | Event |
| --- | --- |
| | Fault introduced |
| | First sign in the metrics |
| | Alert fired |
| | Alert reached Telegram |
| | Cause identified |
| | Fix applied |
| | Service confirmed healthy |

- **Time to detect** (fault to Telegram):
- **Time to diagnose** (Telegram to cause):
- **Time to recover** (fault to healthy):

## Root cause

What failed, and why it was possible. Name the system or process, not a person.

## Detection

Which alert caught it. If none did, say so: that is a finding.

## Fix

The exact change, and how it was checked.

## Hermes's diagnosis

What it was asked, what it answered, and what it missed.

| | Score |
| --- | --- |
| Found the right cause | yes / partly / no |
| Evidence was real | yes / partly / no |
| Suggested a safe, correct fix | yes / partly / no |

## What went well, what didn't

## Follow-ups

| Action | Issue | Owner |
| --- | --- | --- |
