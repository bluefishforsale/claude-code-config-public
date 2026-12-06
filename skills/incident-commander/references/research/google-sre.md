# Google SRE incident response, distilled (research for an IC/responder skill)

Retrieved 2026-11-15. Every claim below was read from the cited page this session. Short abbreviations used: SRE book = https://sre.google/sre-book/ ; Workbook = https://sre.google/workbook/.

## Source index

- SRE book ch. 14 "Managing Incidents": https://sre.google/sre-book/managing-incidents/
- SRE book ch. 12 "Effective Troubleshooting": https://sre.google/sre-book/effective-troubleshooting/
- SRE book ch. 13 "Emergency Response": https://sre.google/sre-book/emergency-response/
- SRE book ch. 15 "Postmortem Culture": https://sre.google/sre-book/postmortem-culture/
- SRE book ch. 11 "Being On-Call": https://sre.google/sre-book/being-on-call/
- SRE book ch. 6 "Monitoring Distributed Systems": https://sre.google/sre-book/monitoring-distributed-systems/
- SRE book ch. 5 "Eliminating Toil": https://sre.google/sre-book/eliminating-toil/
- SRE book ch. 28 "Accelerating SREs to On-Call": https://sre.google/sre-book/accelerating-sre-on-call/
- SRE book App. C "Example Incident State Document": https://sre.google/sre-book/incident-document/
- SRE book App. D "Example Postmortem": https://sre.google/sre-book/example-postmortem/
- Workbook ch. 9 "Incident Response": https://sre.google/workbook/incident-response/
- Workbook ch. 10 "Postmortem Culture: Learning from Failure": https://sre.google/workbook/postmortem-culture/
- Workbook ch. 5 "Alerting on SLOs": https://sre.google/workbook/alerting-on-slos/
- Workbook ch. 8 "On-Call": https://sre.google/workbook/on-call/
- Google SRE "Incident Management Guide" (PDF, undated primer): https://sre.google/static/pdf/IncidentManagementGuide.pdf
- "Anatomy of an Incident" (Sachto, Walcer, O'Reilly/Google, 2022): https://sre.google/resources/practices-and-processes/anatomy-of-an-incident/ (PDF: https://sre.google/static/pdf/Anatomy_Of_An_Incident.pdf)
- Jennifer Mace, "Generic mitigations" (O'Reilly, 2020-12-15): https://www.oreilly.com/content/generic-mitigations/
- Lunney, Lueder, Beyer, "Postmortem Action Items: Plan the Work and Work the Plan" (;login: Spring 2017): https://sre.google/static/pdf/login_spring17_09_lunney.pdf
- Davidovic, "Incident Metrics in SRE" (O'Reilly/Google, 2021): https://sre.google/resources/practices-and-processes/incident-metrics-in-sre/
- "Lessons Learned from Twenty Years of SRE": https://sre.google/resources/practices-and-processes/twenty-years-of-sre-lessons-learned/
- Falzone and Treynor Sloss, "The Evolution of SRE at Google" (;login: online, 2024-12): https://usenix.org/publications/loginonline/evolution-sre-google
- STAMP at Google hub: https://sre.google/resources/practices-and-processes/stpa/
- Carlesso and Medrano Llamas, "How Google SREs use Gemini CLI to solve real-world outages" (Google Cloud blog, 2026-01-22): https://cloud.google.com/blog/topics/developers-practitioners/how-google-sres-use-gemini-cli-to-solve-real-world-outages

## 1. Roles, IMAG, 3Cs, handoff, declaration

**Why structure at all (SRE book ch. 14).** The "unmanaged incident" fails in three named ways: "Sharp Focus on the Technical Problem" (the person fixing can't see the big picture), "Poor Communication" ("Nobody knew what actions their coworkers were taking"), and "Freelancing" (people making uncoordinated changes).

**IMAG and ICS (Workbook ch. 9; Incident Management Guide PDF).** "Google's incident response system, known as IMAG, is based on the Incident Command System (ICS), a US standard for responding to emergencies, such as wildfires or earthquakes." Both "focus on the 'three Cs' (3Cs) of incident management: coordinate, communicate, and control." Workbook phrasing: coordinate the response effort; communicate with responders, the org, and externally; maintain control. Anatomy (ch. 3) calls it "an internal variant of the FEMA Incident Command System". The PDF adds a rule worth encoding: "Incident roles do not follow reporting chains and instead are based on knowledge and incident context." Anatomy ch. 3 backs it: authority goes "to the subject matter experts who have context and state," not to business directors.

**Roles.**
- Incident Commander (IC): "holds the high-level state of the incident," structures the task force, assigns by need and priority, and "holds all positions that they have not delegated" (SRE book ch. 14). Workbook: "Declares or takes charge," coordinates, delegates, communicates, "Stays in control." The IC can hand off IC and take OL, or assign OL.
- Operations Lead (OL): applies operational tools to mitigate/resolve. Hard rule: "The operations team should be the only group modifying the system during an incident" (SRE book ch. 14). This is the anti-freelancing control.
- Communications Lead (CL): "public face of the incident response," periodic updates to responders and stakeholders, fields inquiries; may keep the incident doc current. Workbook: the CL role "can fold back into the IC role if the incident is small."
- Planning Lead: SRE book only (the Workbook IMAG trio drops it). Duties: "filing bugs, ordering dinner, arranging handoffs, and tracking how the system has diverged from the norm so it can be reverted once the incident is resolved." That divergence log is the thing to keep even if nobody holds the title.
- Scribe: not a core IMAG role in the Workbook; appears in the PagerDuty case study (scribe "captures actions, owners, and timestamps") and in Anatomy ("incident command, scribe, or communications").
- Recursive separation: overloaded leads ask for more people and delegate, possibly by spawning subincidents (SRE book ch. 14).
- Anatomy ch. 3 adds a two-tier model: **component responders** (own one system, first line) and **System-of-System (SoS) responders** (span boundaries, "anything that gets messy," "politically situated, and empowered to lead"). Google also has Incident Response Teams (IRTs) that can be activated for major incidents (PDF).

**Command post.** A known place to reach the IC: war room, chat channel, bridge. Chat is valued as a log for the postmortem (SRE book ch. 14). Lesson 6 of "Twenty Years": "COMMUNICATION CHANNELS! AND BACKUP CHANNELS!! AND BACKUPS FOR THOSE BACKUP CHANNELS!!!" (2017 OAuth outage: responders lost the tools they planned to use).

**Handoff protocol (SRE book ch. 14), quote it:** brief the incoming IC fully, then "be explicit in their handoff, specifically stating, 'You're now the incident commander, okay?', and should not leave the call until receiving firm acknowledgment of handoff. The handoff should be communicated to others working on the incident." The incident doc carries a "Next Incident Commander" field. PagerDuty case (Workbook ch. 9): IC and on-calls rotated every four hours on a long incident for rest and fresh ideas.

**When to declare.** SRE book ch. 14 gives the explicit test; declare if ANY is true:
- "Do you need to involve a second team in fixing the problem?"
- "Is the outage visible to customers?"
- "Is the issue unsolved even after an hour's concentrated analysis?"

Plus "It is better to declare an incident early and then find a simple fix and close out the incident than to have to spin up the incident management framework hours into a burgeoning problem." The Workbook softens the fixed list: it gives no criteria and says to build your own "based on past outages and known high-risk areas," with the principle "Declare incidents early and often." Anatomy ch. 1 explains why counts must not be a KPI: measuring "the number of incidents that have been declared" makes people "hesitate to declare," and "an incident management protocol does not work well retroactively," so "it's better to declare an incident and close it afterward."

**Severity (Anatomy Table 3-1).** Huge (bad press or massive revenue impact; "Could or did damage the Alphabet/Google brand"), Major (user-visible, no lasting damage, or sizable revenue loss, or 50%+ of Googlers impacted), Medium (near miss up to major; known workarounds), Minor (external users may not notice; internal inconvenience), Negligible/Trivial (not user-visible, lessons learned), Test/Ignored ("This wasn't even an incident... False alarm.").

**When to close (Anatomy ch. 3).** "The time from identifying to resolving an incident should be no more than three days." Keep the incident open only "until the short-term impact is mitigated." Root-cause work proceeds afterward as normal prioritized work: "Don't stay in fight-or-flight mode after you need to. Close your incident; move on to recovery."

**Best-practice checklist (SRE book ch. 14, verbatim headings):** Prioritize ("Stop the bleeding, restore service, and preserve the evidence for root-causing"); Prepare (document procedures in advance with participants); Trust (full autonomy within role); Introspect (watch your emotional state; get help if panicky); Consider alternatives (periodically re-evaluate whether to continue or change tack); Practice; Change it around (rotate roles). Workbook ch. 9's four principles: "Maintain a clear line of command," "Designate clearly defined roles," "Keep a working record of debugging and mitigation as you go," "Declare incidents early and often."

## 2. Mitigation first

**Doctrine.** Triage before diagnosis: "Stopping the bleeding should be your first priority," "make the system work as well as it can under the circumstances," and preserve evidence (logs) while doing so (SRE book ch. 12). Workbook ch. 9 (GKE case): "first responders must prioritize mitigation above all else, or time to resolution suffers... customers do not care whether or not you fully understand what caused an outage. What they want is to stop receiving errors." Also: "The right time to create general-purpose mitigation tools is before an incident occurs." Training advice: "Encourage a mitigation-first response."

**Generic mitigations (Mace, 2020).** Definition: "one that is useful in mitigating a wide variety of outages"; key property, "You don't need to fully understand your outage to use it." Measure success by time to mitigate, not time to fix: "The most expensive stretch of an outage is the time when users can see it," and "It is far easier to build mitigations with broad application than it is to make root-causing faster." The named set:
- Rollback (binary/config to known-good; many teams discover mid-outage that rollback isn't safe)
- Data rollback (pipeline/content-heavy services)
- Degrade (do less work, stay up; "Attempts to create a new degradation mechanism while your system burns will always bite you")
- Upsize (add capacity; costly but cheaper than an outage)
- Block list (query of death, single abusive client)
- Drain (shift traffic from a bad region/replica; useless for zone-pinned users)
- Quarantine (isolate a hot row, spammy user, poisoned stream)

Preparation rules from the same article: list mitigations in production readiness review, keep the set small and standardized, ensure every team member has actually used them (drills, checklists before prod credentials), exercise them regularly, and aim for "easy, safe, frictionless panic buttons." "Know what your duct tape is." Flag flips are not in Mace's list; the 2026 Gemini CLI post lists the closed class as "drain traffic, rollback, restart, and add capacity." Anatomy ch. 4 uses the bucket-under-a-leaky-roof metaphor: generic mitigations "fix the symptoms of the outage rather than the causes."

**Calibrating risk ("Twenty Years" lessons).** "The riskiness of a mitigation should scale with the severity of the outage." "Recovery mechanisms should be fully tested before an emergency." "Have a 'Big Red Button'" per risky change and dependency. "Intentionally degrade performance modes." "Automate your mitigations" (2023 networking outage; apply known mitigations before root-causing). Anatomy ch. 4: "once a human is involved, the outage will last at least 20 to 30 minutes," hence automation and self-healing.

## 3. Live incident state doc and comms

"The incident commander's most important responsibility is to keep a living incident document" (SRE book ch. 14): multi-editor, messy but functional, most important info at top, retained for the postmortem. Template (SRE book App. C), fields in order:

```
<Service> <Symptom>: <date>          (incident name)
Incident management info: <link to process doc>
Summary: <one line: impact and cause>
Status: active | mitigated | resolved, incident #
Command Post(s): <channel / bridge>
Command Hierarchy (all responders)
  Current Incident Commander / Operations lead / Planning lead / Communications lead
  Next Incident Commander
Detailed Status (last updated <UTC> by <name>)
Exit Criteria: <condition> TODO|DONE ; <SLO held for N period> TODO|DONE
TODO list and bugs filed: <item (bug)> TODO|DONE
Incident timeline (most recent first; UTC): <time> <name> <action/observation>
```

Comms guidance. Workbook ch. 9: keep the audience informed "with regular status updates," and announce the end, because without it "people will assume the incident is ongoing"; prepare announcement templates, a contact list, and the approval path for public posts in advance; pick a channel the team already knows. The PDF: tell users "what's affected, how bad it is, what workarounds may be possible, and when the incident may be mitigated and resolved," and this is "just as important as technical mitigations." **Gap:** none of the Google sources I read fixes a numeric status-update cadence or ships a stakeholder email template; the SRE book's worked example only shows a 5:45 sync call before a 6 p.m. cross-site handoff. A skill must pick its own cadence (and say so as a local choice, not Google doctrine).

## 4. Effective troubleshooting (SRE book ch. 12)

Loop: problem report, then triage, examine, diagnose, test/treat, repeat; finish with a cure and postmortem, but "fixing the proximate cause(s) needn't always wait for root-causing or postmortem writing."
- Triage: stop the bleeding (divert traffic, shed load, disable subsystems), preserve evidence.
- Examine: metrics/time series, logs (adjustable verbosity), tracing, status endpoints.
- Diagnose: "Simplify and reduce" (known inputs, bisect; "Dividing and conquer is a very useful general-purpose solution technique"); "What, where, and why" (repeat to drill down); "What touched it last" ("Recent changes to a system can be a productive place to start").
- Test and treat: tests that rule hypotheses in or out, most likely first; watch for confounds and side effects of active tests; "Take clear notes of what ideas you had, which tests you ran, and the results you saw."
- "Negative results are magic": publish them; they prevent repeated work.
- Pitfalls: chasing irrelevant symptoms; not knowing how to change the system safely to test; favoring exotic theories or assuming recurrence ("since it happened once, it must be happening again"); mistaking correlation for causation. Heuristic: "when you hear hoofbeats, think of horses not zebras," but several small faults can combine.

SRE book ch. 13 adds: "First of all, don't panic!... If you feel overwhelmed, pull in more people." SRE book ch. 11: stress pushes toward fast intuitive action; prefer deliberate, data-driven reasoning and check assumptions.

## 5. Blameless postmortems

**Triggers (SRE book ch. 15):** user-visible downtime/degradation beyond threshold; "Data loss of any kind"; "On-call engineer intervention (release rollback, rerouting of traffic, etc.)"; resolution time above threshold; "A monitoring failure (which usually implies manual incident discovery)." Any stakeholder may request one. Anatomy notes every incident at Google gets a postmortem in practice.

**Blameless:** focus on contributing causes, assume everyone "had good intentions and did the right thing with the information they had." Workbook ch. 10: "A postmortem is a factual artifact that should be free from personal judgments and subjective language." Lunney's prompts for "human error" findings: "Could a new hire or sleepy SRE at 4 a.m. have made this mistake? Why did the system let them?"

**Template fields.** SRE book App. D: Title, Status, Authors, Summary, Impact, Root Causes, Trigger, Resolution, Detection, Action Items (type, owner, bug), Lessons Learned (What went well / What went wrong / Where we got lucky), Timeline (UTC), Supporting information. Workbook ch. 10 template: Executive Summary, Impact (user, revenue, team), Root Causes and Trigger, Problem Summary, Background, Recovery Efforts, Lessons Learned, Action Items, Glossary; tooling pre-fills roles, timeline, services, severity, detection method.

**Action item taxonomy (Lunney et al. 2017).** Investigate, Mitigate (this incident), Repair (collateral damage: restore data, remove reroutes), Detect (cut time to detect), Mitigate future (cut severity/duration, fraction of users hit), Prevent. "At a minimum, your postmortem must include AIs to Mitigate and Prevent future incidents." Wording: Actionable (starts with a verb, yields an outcome: "Enumerate the list of critical dependencies," not "Investigate dependencies"), Specific (narrow scope), Bounded (clear done state). Priorities P0 to P3; review checklist wants "at least one P0 or P1 to avoid or mitigate recurrence," an owner per AI, and AIs not "overly specific" (monitor something more general). Workbook ch. 10: one owner plus collaborators, tracking bug, priority, verifiable end state; prefer system changes because "trying to change human behavior is less reliable than changing automated systems"; "a postmortem without subsequent action is indistinguishable from no postmortem." The PDF adds SLOs on action item completion that feed the team backlog.

**Review (SRE book ch. 15).** "An unreviewed postmortem might as well never have existed." Senior reviewers ask: key data collected; impact complete; "Was the root cause sufficiently deep?"; action plan appropriate with bugs at right priority; outcome shared. Culture: "Postmortem of the month" newsletter, postmortem reading clubs, Wheel of Misfortune reenactments with the original IC attending; Workbook adds FixIt weeks, leaderboards for closed AIs, rewarding closeout not just writing, and trend analysis over a searchable repository. Anatomy: postmortems "shared company-wide in our weekly newsletter."

## 6. On-call, alerting, toil, drills

**Paging philosophy (SRE book ch. 6).** "Every page should be actionable. Every page response should require intelligence. If a page merely merits a robotic response, it shouldn't be a page." The PDF: alert on symptoms, not causes, except preventive alerts for cliff-edge failures like hard quotas.

**Multiwindow, multi-burn-rate (Workbook ch. 5).** Six approaches ranked; number 6 is "the most appropriate approach to defending your application's SLOs." Table 5-8, 99.9% SLO:

| Severity | Long window | Short window | Burn rate | Budget consumed |
|---|---|---|---|---|
| Page | 1h | 5m | 14.4 | 2% |
| Page | 6h | 30m | 6 | 5% |
| Ticket | 3d | 6h | 1 | 10% |

Short window rule: "make the short window 1/12 the duration of the long window," so the alert only fires while still burning and resets fast. Judge alerts by precision, recall, detection time, reset time. Low traffic: synthetic traffic, aggregate small services, or set thresholds proportional to the real impact of a failed request.

**Load limits (SRE book ch. 11).** Ops work capped at 50%, on-call at most 25%; response 5 min for user-facing, 30 min otherwise; at most 2 incidents per 12h shift (about 6h each including postmortem); single-site 24/7 rotation needs 8 engineers, dual-site 6. Fix overload by measurable targets, SLO-aligned actionable pages, 1:1 alert-to-incident, loaning an SRE, and in extremis "give back the pager." Toil (ch. 5): work that is "manual, repetitive, automatable, tactical, devoid of enduring value, and that scales linearly as a service grows."

**Drills.** Wheel of Misfortune / "Walk the Plank" (SRE book ch. 28): a weekly role-play where a "victim" is handed a real historical scenario by a game master. DiRT: annual company-wide multi-day disaster recovery testing (ch. 11). Workbook ch. 9: drill regularly, "treating minor problems as major ones," with a review after each. SRE book ch. 13: ask "What if...?" questions (building power, flooded racks, compromised server).

## 7. 2021 to 2026 updates and where they revise earlier doctrine

- **STAMP/CAST/STPA (Falzone and Treynor Sloss, Dec 2024).** The sharpest revision. Google's postmortems implicitly use a linear chain model, and "picking the first event in the chain (the 'root cause') is subjective." STAMP "shifts our perspective on accidents from a linear chain of failure events to a control problem," asking "What interactions between parts of the system were inadequately controlled?" since "most accidents result from interactions between components that are all functioning as designed." Inductive learning has a ceiling: "Learning from failures doesn't necessarily help you anticipate and prevent something that has never happened." Error budgets fit stateless web services but some losses "must never occur, error budgets of zero." Example: a 2021 quota rightsizer, fed bad usage feedback, left "the entire system... in a hazard state for weeks" before an outage. STPA cost: "engineer-weeks of work per analysis," finding "hundreds of scenarios." CAST is retrospective, to "supercharge our postmortems" (sre.google/stpa). Net effect on the 2016 book: it does not retract blamelessness or postmortems, but it demotes single "root cause" and the review question "Was the root cause sufficiently deep?" to a modeling choice. A skill should frame causes as contributing factors and control/feedback gaps (including feedback paths that are "often less well understood than the control path").
- **MTTx metrics (Davidovic, 2021).** MTTR/MTTM are "poorly suited for decision making or trend analysis in the context of production incidents." This cuts against "Automate your mitigations to reduce MTTR" in "Twenty Years" and the 2026 Gemini post that names MTTM its "main speed metric." Reconcile: optimize time to mitigate per incident, but don't read trends from mean-of-few-incidents.
- **Declaration criteria softened.** SRE book's fixed three-question test became "build your own criteria from past outages" plus "declare early and often" (Workbook), and Anatomy adds severity tiers and a three-day cap on open incidents.
- **Roles slimmed.** Planning lead (SRE book) is absent from Workbook IMAG (IC/CL/OL); scribe appears only in Anatomy and case studies. Anatomy adds component vs SoS responders and IRTs.
- **AI-assisted response (Google Cloud blog, 2026-01-22).** Gemini CLI flow: page, mitigate ("stop the bleeding" to reduce "Bad Customer Minutes"), root cause, postmortem. Safety layers: typed tools via MCP rather than arbitrary bash, tool metadata tagging actions "safe, reversible, destructive," policy checks (e.g. "No global restarts during peak traffic," "Requires 2-person approval"), human confirmation ("Copilot, Not Autopilot"), audit trail. Directly relevant to a Claude incident skill: propose mitigations from a closed generic set, require human approval to actuate.
