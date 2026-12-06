# Sources

Why this file exists: every doctrine claim in this skill traces back to a source a reader can check. The full research notes (quotes, URLs, verification tags, and where sources disagree) are in `research/`, compiled 2026-11-15. This file is the short index.

Verification: **[V]** read on the primary page; **[S]** search snippet or secondary write-up only; **[U]** background knowledge, not checked.

## Live response

| Claim in the skill | Source | |
|---|---|---|
| Unmanaged incidents fail by fixation, poor comms, freelancing; IC/Ops/Comms/Planning roles; only Ops modifies the system; handoff script "You're now the incident commander, okay?"; declare on second team / customer-visible / unsolved after an hour | Google SRE book ch. 14, https://sre.google/sre-book/managing-incidents/ | [V] |
| 3Cs, IMAG based on ICS, "declare early and often", mitigation first | Google SRE Workbook ch. 9, https://sre.google/workbook/incident-response/ | [V] |
| Working doc template, divergence (Planning lead) | SRE book App. C, https://sre.google/sre-book/incident-document/ | [V] |
| Close within about three days; roles follow knowledge, not reporting chain | Anatomy of an Incident (2022), https://sre.google/resources/practices-and-processes/anatomy-of-an-incident/ | [V] |
| Generic mitigations: rollback, data rollback, degrade, upsize, block list, drain, quarantine; time to mitigate | Mace, https://www.oreilly.com/content/generic-mitigations/ | [V] |
| Troubleshooting loop, "negative results are magic", what touched it last | SRE book ch. 12, https://sre.google/sre-book/effective-troubleshooting/ | [V] |
| Rollback before roll-forward; schema exception | Google CRE, https://cloud.google.com/blog/products/gcp/reliable-releases-and-rollbacks-cre-life-lessons/ | [V] |
| Typed tools tagged safe/reversible/destructive, human approval, "Copilot, Not Autopilot" | Google Cloud blog, Gemini CLI for outages (2026-01-22) | [V] |
| IC phrases ("strong objections", no "can someone", timeboxes), IC is not a resolver, severity SEV1-5, don't litigate severity mid-call, no ETAs, 20-30 min cadence, "if in doubt, post it out" | PagerDuty Incident Response guide, https://docs.pagerduty.com/ops-guides/incident-response-guide/ | [V] |
| Channel per incident, state doc with how-to-revert, Current Status / Next Steps update format, "root cause currently unknown" line | Atlassian incident handbook, https://www.atlassian.com/incident-management/handbook/incident-response | [V] |
| CAN status reports (Conditions, Actions, Needs); Under Control / All Clear | Slack, https://slack.engineering/all-hands-on-deck/ | [V] |
| Announce actions first, threads for side investigations, "escalation is always fine" | Hebert, Honeycomb, https://www.honeycomb.io/blog/incident-response-at-honeycomb | [V] |
| Severity within 15 min | Monzo, https://monzo.com/blog/2019/07/08/how-we-respond-to-incidents | [V] |
| What-just-changed first, keep last good config, canary, DERP review questions | Maurer, Fail at Scale, https://queue.acm.org/detail.cfm?id=2839461 | [V] |
| More than 50% of worst Meta incidents from code/config changes; SEV0 worst | @Scale, https://atscaleconference.com/the-evolution-of-aiops-at-meta-beyond-the-buzz/ | [V] |
| Out-of-band path shared fate, staged load ramp | Meta Oct 2021, https://engineering.fb.com/2021/10/05/networking-traffic/outage-details/ | [V] |
| Coincidence misdiagnosed as DDoS | Cloudflare 2025-11-18, https://blog.cloudflare.com/18-november-2025-outage/ | [V] |
| Read-back before destructive actions (no primary source mandates a two-person rule) | GitLab 2017, AWS S3 2017 (see research notes) | [V] cases, rule is inferred |
| Decompensation, cross-purposes, stuck in outdated plan | Woods, graceful extensibility | [S] |
| Incident types instead of severities | Hebert, "Against Incident Severities and in Favor of Incident Types", Honeycomb blog, 2024-11-04 (URL not captured) | [V] |

## Learning review

| Claim in the skill | Source | |
|---|---|---|
| No isolated cause; small failures combine | Cook, How Complex Systems Fail, https://how.complexsystems.fail/ | [V] |
| 5 whys leads to "who"; cause is constructed | Allspaw, Infinite Hows, https://www.kitchensoap.com/2014/11/14/the-infinite-hows-or-the-dangers-of-the-five-whys/ | [V] |
| Counterfactuals circumvent inquiry | Hochstein, https://surfingcomplexity.blog/2019/08/22/the-problem-with-counterfactuals/ | [V] |
| Human error as starting point | Dekker, Field Guide | [S] |
| Linear root cause is subjective; STAMP/CAST at Google | Falzone and Treynor Sloss, https://usenix.org/publications/loginonline/evolution-sre-google | [V] |
| CAST steps and controller questions | Leveson; CAST Handbook not fetched (TLS error) | [S]/[U] |
| Howie: tagging, multiple timelines, chats, 2-5 themes | https://docs.pagerduty.com/ops-guides/howie-guide/ | [V] |
| Learning separate from fixing | Allspaw, https://www.adaptivecapacitylabs.com/blog/2020/05/06/how-learning-is-different-than-fixing/ | [V] |
| No repeat incidents | Hebert, https://www.honeycomb.io/blog/no-repeat-incidents | [V] |
| Action item types, verb-first, owner, priority | Lunney et al., https://sre.google/static/pdf/login_spring17_09_lunney.pdf | [V] |
| "Could a new hire or sleepy SRE at 4 a.m. have made this mistake?" | same | [V] |
| DERP escalation question | Maurer, above | [V] |
| MTTx poorly suited to trends | Davidovic, https://sre.google/resources/practices-and-processes/incident-metrics-in-sre/ | [V] |
| MTTR unreliable, near misses | Nash, VOID, SREcon22 https://www.usenix.org/conference/srecon22americas/presentation/nash | [V] abstract, numbers [S] |
| Shallow vs thick incident data, sacrifice decisions | Allspaw, "Moving Past Shallow Incident Data", Adaptive Capacity Labs, 2018-03-23 | [V] |

## AI responders

| Claim | Source | |
|---|---|---|
| 11.34% RCA accuracy, confident regardless, rubber-stamping, prompt injection via logs | Budichenko, SREcon26 Americas, https://www.usenix.org/conference/srecon26americas/presentation/budichenko | [V] slides |
| Where in the loop humans sit; easy to pause | Hebert, https://www.honeycomb.io/blog/ai-where-in-the-loop-should-humans-go | [V] |
| Show reasoning and uncertainty, "one possibility" | incident.io, https://incident.io/building-with-ai/avoiding-the-ironies-of-automation | [V] |

## Known gaps

- Meta's full SEV0-SEV4 rubric is not public. "IMOC" is Atlassian's term, not verified as Meta's.
- No primary source sets a numeric status cadence besides PagerDuty's 20 to 30 minutes. This skill's per-SEV cadence is a house choice.
- STELLA, Safety-II/ETTO and Just Culture were not re-read this session.
