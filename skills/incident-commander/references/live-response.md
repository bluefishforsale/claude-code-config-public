# Live response

Why this file exists: it gives the concrete mechanics behind the Respond loop in `SKILL.md`: severity and cadence, the working doc, call phrases, the mitigation ladder, change control, comms templates, handoff, and close. Where sources disagree, this file picks one answer and says so. Citations are in `sources.md`.

## Severity and type

Sources agree: declare early, and when unsure pick the more severe level. Google, PagerDuty, incident.io and Meta all say this. Meta goes further and calls more SEVs a sign of a healthier culture, not a worse one.

| SEV | Meaning | Examples | Pulse cadence |
|---|---|---|---|
| 1 | Broad user-visible outage, data loss or data at risk, security exposure | primary site down, name resolution down everywhere, credentials or backups compromised | every 20 min |
| 2 | Core function degraded for many, or no remaining redundancy on something critical | a main service down, deploy pipeline broken, last healthy replica of something critical | every 30 min |
| 3 | Limited or partial impact, a workaround exists, or likely to become SEV2 if ignored | one service crash-looping but still serving, disk at 95% | every 60 min, or on change |
| 4 | No user impact yet, action needed in business hours | near miss, degraded redundancy with time to spare | at open and close |

Hebert argues for incident types *instead of* severities, because SEV scales mix impact with workload and invite gaming. This skill keeps SEV, since it drives cadence and is the common vocabulary. It borrows only the two types that change the workflow, as flags:

- **`security`:** private channel, no public detail, never paste vault paths or secrets, and loop in whoever owns credentials.
- **`time bomb`:** latent and not yet hurting, but it will. Mitigate the trigger (for example, don't reboot) and treat it as SEV3 or higher even with zero current impact.

On the full path, the pulse runs from a `CronCreate` reminder, because the agent has no clock between turns (see `SKILL.md`, Time). The pulse cadence is this skill's choice. PagerDuty calls 20 to 30 minutes typical for a major incident and flags more frequent updates as an anti-pattern. Google publishes no number.

Rules:

- **The IC sets severity and changes it unilaterally, with no debate on the call.** PagerDuty says don't litigate severity mid-incident; Atlassian, incident.io and Rootly say adjust it as facts arrive. This skill does both: the IC adjusts, nobody argues, and the doc records the original and current severity.
- **Set severity within 15 minutes of declaring.** Monzo's bot nags until it's set.

## Working doc

One doc, one channel, one IC. The IC's most important artifact. Keep the most important information at the top. It can be messy, but it must be current.

```markdown
# <Service> <symptom> (<YYYY-MM-DD>)

Status: active | mitigated | resolved · SEV<n> (opened as SEV<n>) · Flags: <security | time bomb | none>
Started: <UTC> · Declared: <UTC> · Mitigated: <UTC> · Resolved: <UTC>
Command post: <channel / session>
IC: <name> · Ops: <name> · Comms/scribe: <name> · Next IC: <name or TBD>

## Summary (update every pulse)
<one or two lines: user impact, current state, current plan>

## Impact
Who / what / how many / since when / data at risk?

## Current status (last updated <UTC> by <name>)
- Conditions:
- Actions in flight (owner, timebox, expires at):
- Needs:

## Hypotheses
| # | Hypothesis | Raised by | For | Against | Would disprove | State (live/dismissed/confirmed) |

## Divergence log (every change to prod during the incident)
| UTC | Who | What changed | Why | How to revert | Reverted? |

## Follow-up ledger (append as found; cut tickets only after close and alerts stop)
| # | Type | Title (verb first) | Evidence | Scope (all instances) | Found (UTC) | State (open/dropped: reason) |

## Exit criteria
- [ ] <user-facing signal back to normal>
- [ ] <SLO / error rate holds for N minutes>
- [ ] <divergence log entries reverted or made permanent>
- [ ] <related alerts stopped (quote the live check)>

## Timeline (UTC, newest first)
- <time> <who> <observation | action | decision>
```

The divergence log combines Google's Planning lead duty with Atlassian's rule to log "who changed what, when, how, why, how to revert." It is what makes "resolved" checkable.

## IC mechanics

Phrases adapted from PagerDuty's IC guide. They matter when more than one human is on the call. Solo, keep the substance.

- **Open:** "I'm the incident commander for <name>. Ops is <name>, comms and scribe is me." If it's unclear who's IC, ask: "Is there an IC?"
- **Assign:** give each task to one named person, with a timebox in minutes, and confirm they understood. Never "can someone..." (bystander effect). Follow up when the timebox expires.
- **Decide:** "Making the wrong decision is better than making no decision." Propose, then ask: "Any strong objections?" Then "Hearing none, we're proceeding." Asking for *strong* objections cuts crosstalk.
- **Lull:** "While we wait for <X>, here's where we are: ..." Then "Any other actions or proposals?"
- **Announce before acting.** Anyone about to touch prod says so in the channel first, so others can object (Honeycomb). Narrate in the channel even when it feels like talking to yourself (Atlassian).
- **Side investigations** go in threads or sub-sessions. Their findings get posted back to the main channel.
- **Escalation is always fine.** Page the specific owner, not everyone. Asking for help is never a failure.
- **Span of control:** ask "Is anyone overwhelmed?" When the call saturates, split work into sub-leads or send people away. Don't keep everyone on the call.
- **Watch for the three breakdowns** (Woods):
  - *decompensation*: falling behind the tempo;
  - *cross-purposes*: two people acting on the same system;
  - *stuck in an outdated plan*: still running a plan the evidence no longer supports.

  Say it out loud when you see one.
- **Does the IC touch the keyboard?** PagerDuty and Slack say never; incident.io allows it on small incidents; Google has the IC hold every role not delegated. This skill's rule:
  - The agent-as-IC runs read-only diagnosis itself; that is cheap and fast.
  - The agent never executes writes without a per-action go.
  - At SEV1 with two or more humans, the IC delegates even diagnosis and stays on coordination.
- **Sacrifice decisions:** deliberately giving up something to save more, for example stopping writes to protect data, or shedding a feature to save the core. Name the decision, name who owns it, and log it. Say explicitly that the owner has authority to make it.

## Triage and diagnosis loop

From Google SRE ch. 12 and Meta's "Fail at Scale":

1. **Stop the bleeding and preserve evidence.** Copy logs and state before a restart wipes them, when that costs seconds, not minutes.
2. **Ask "what just changed?" first.** Check deploys, merges, config pushes, flag flips, cert expiries, timers, upstream providers, and traffic shape. Meta attributes over 50% of its worst incidents to code and config changes, and most incidents land on weekdays when people ship.
3. **Examine:** metrics over time, logs at the right verbosity, status endpoints, recent alerts and silences.
4. **Diagnose:**
   - simplify and bisect;
   - ask "what, where, why", repeated to drill down;
   - think horses, not zebras, while remembering several small faults can combine.
5. **Test:** most likely and cheapest first. Watch for confounds and side effects of active tests. Write down every idea, test, and result. Negative results are magic: they stop others repeating the same work.
6. **Pitfalls to name out loud:**
   - chasing irrelevant symptoms;
   - correlation taken for causation;
   - "it happened before, so it's that again";
   - one compelling hypothesis crowding out the rest.

   Cloudflare 2025 is the warning case: a coincidental status page outage made responders suspect a DDoS while the real trigger was a config change. Hold change hypotheses against attack hypotheses.

## Mitigation ladder

"You don't need to fully understand your outage to use it" (Mace). Measure time to mitigate, not time to fix. Roughly in order of preference, cheapest and most reversible first:

| Mitigation | When | Caveat |
|---|---|---|
| Rollback (code or config to last known good) | Start time lines up with a change | "Far too many think they have safe rollbacks, only to learn otherwise." Schema changes may not roll back. |
| Feature flag off / kill switch | A new feature is implicated and the flag exists | Only if the flag already exists. Don't build one mid-fire. |
| Restart / bounce | Wedged process, leaked resources, stale state | Can destroy evidence (grab it first). It masks crash loops, so it's a mitigation, not a fix. |
| Drain / shift traffic | One replica, host, or region is bad and others have headroom | Useless for pinned users. Check the receivers' capacity first. |
| Degrade | Overload; shed non-critical work | Use only degradation modes that already exist. "Attempts to create a new degradation mechanism while your system burns will always bite you." |
| Upsize | Capacity exhaustion (CPU, memory, disk, connections) | Cheap compared to an outage. Disk: free reversible space first. |
| Block list | A query of death or one abusive client | Make it narrow, time-bound, and logged in the divergence log. |
| Quarantine | A poisoned row, user, stream, or hot key | Isolate rather than delete. |
| Data rollback | Corrupt data written | Highest risk. Restore to a side location first, then verify. |

**Rollback beats roll-forward** (Google CRE). "A hastily deployed roll-forward fix ... takes you further from a known-good state." Roll forward only when the rollback itself is unsafe (for example, schema changes), or to remove a breakage the rollback introduced.

**Scale risk to impact.** A SEV1 justifies a riskier mitigation than a SEV3 does. If the mitigation's blast radius is bigger than the incident's, don't do it.

**Proposal shape (every write):**

```
Action:         <exact command or change>
Target:         <host / unit / scope, read back exactly>
Blast radius:   <what else this touches; worst case>
Backout:        <exact revert>
Signal:         <metric or check that proves it worked, and how long to wait>
```

Then wait for an explicit go. Before anything destructive or fleet-wide, read back the target host and scope. No primary source mandates a two-person rule, but GitLab 2017 (a database wiped on the wrong host) and AWS S3 2017 (a mistyped input) are why the read-back exists.

**Change control during an incident.** Only changes the IC assigned land. Everything else holds:

- unrelated merges (especially where merge is deploy);
- scheduled maintenance;
- "while I'm in here" fixes.

The rule comes from Google: the Ops lead is the only one modifying the system.

**Recovery ramp.** Bring load back in stages. Meta 2021 brought services back in stages because snapping tens of megawatts of load back at once risked a second outage. Expect restarts with safety checks to take longer than planned (AWS S3 2017). Watch for thundering herds when caches are cold and clients reconnect.

**Out-of-band check.** If the thing that's down might be what you use to fix it, confirm the out-of-band path before relying on it. That covers DNS, the monitoring host, the SSH jump, the chat tool, and the status page. Meta 2021's out-of-band network went down with everything else. AWS's status dashboard depended on S3.

## Status pulse templates

Write these as full plain sentences, in UTC, with no internal jargon in external messages.

**Internal pulse** (Slack's CAN format plus Atlassian's next-update rule):

```
[<incident name>] SEV<n> · <active|mitigated> · <UTC>
Summary: <1-2 sentences: impact now, in user terms>
Conditions: <what's true right now, 2-4 bullets>
Actions: <in flight, owner, timebox>
Needs: <help, access, decisions wanted>
Cause: <"unknown, investigating N hypotheses" or the current contributing-factor picture>
Follow-ups: <n> in ledger (cut after close)
Next update: <UTC>
```

Write "cause currently unknown" rather than leaving the line out. Silence reads as either "fixed" or "nobody's on it."

**External / user-facing**, if a status page or users exist. Draft it, the IC approves it, then post it. Re-check with the IC just before posting, because state moves. The phrases below are PagerDuty's.

- Investigating: "We are aware of an issue affecting <user-visible symptom> and are investigating."
- Identified: "We have identified the issue and are working on a fix."
- Fix deployed: "A fix has been applied and we are monitoring."
- Resolved: "The issue has been resolved. <one line on impact window>."

Rules:

- Describe the symptom users see. Admit fault and offer workarounds.
- Don't give ETAs (PagerDuty). If pressed, say "minutes" or "hours" (incident.io).
- Never name internal systems.
- "If in doubt, post it out."

**Announce the end.** Without an end message, people assume the incident is still going.

## Handoff

Hand off when:

- a shift ends;
- fatigue sets in: track hours awake and hours on the incident, and swap at about 4 to 6 hours on a long incident;
- the context window is running out;
- a human takes IC.

The arrival of someone more senior does not by itself mean IC changes.

Write the handoff note first:

```
Handoff: <incident> at <UTC>
State: <active/mitigated>, SEV<n>, impact now: ...
Hypotheses live: ...   dismissed: ...
Actions in flight: <owner, expires>
Divergence log: <n> unreverted changes (see doc)
Open asks / decisions pending: ...
Next check: <what, when>
```

Then say "You're now the incident commander, okay?" Stay until the new IC acknowledges. Announce the change to everyone on the incident and update the doc's IC field.

For agent-to-agent or session-to-session handoff, write the note to `~/.handoff/<repo>/`, and append the working doc's path. Never write it to a web-hosted page.

## Close

- **Mitigated:** user impact has stopped and the exit criteria have held for a soak period. Post a "mitigated" pulse.
- **Resolved:** every divergence-log entry is reverted or made permanent through normal change control, and repair is done. Post a final message.
- **Close fast.** Google keeps an incident open only until short-term impact is mitigated, with a ceiling of about three days. Deeper work becomes prioritized normal work: "Don't stay in fight-or-flight mode after you need to."
- **Then:**
  1. Confirm both gates: the incident is declared over, and the related alerts have stopped (run the live check and quote it).
  2. Cut tickets from the follow-up ledger (`SKILL.md` step 10) using the format below. Present them as one set, then file each after the human's go.
  3. Queue the learning review per `learning-review.md`. The review refines these tickets; it does not replace them.

### Follow-up ticket format

```markdown
Title: <verb-first outcome>   (e.g. "Order the build host VM boot so the registry cache starts first")
Type: Prevent | Detect | Investigate | Mitigate-future | Repair   ·   Priority: P0-P3
Incident: <working doc or review link>

## Condition
What is true about the system that let this happen, with evidence (file:line, log line, metric, config read).

## Scope
Every place the same pattern exists (from a repo grep), not just the instance that broke.

## Done when
A verifiable end state: a command whose output proves it, or a drill that passes.

## Notes
Traps for whoever does it (blind spots, related issues, specs it touches).
```

An Investigate ticket states the hypothesis, the question that settles it, and what each answer would change.
