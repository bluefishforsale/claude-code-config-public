# Incident command research: Meta plus industry playbooks

Input for an incident-commander skill. Every claim carries a source URL. "UNVERIFIED" marks things I searched for and could not confirm from a primary source. Fetched 2026-11-15.

## 1. Meta / Facebook

### SEV levels (partially public only)

- Meta's public material confirms the scale runs from SEV0 (worst) downward. An @Scale AIOps talk says Meta's worst critical incidents are "internally called SEV0, SEV1, and SEV2, with SEV0 being the most severe." https://atscaleconference.com/the-evolution-of-aiops-at-meta-beyond-the-buzz/
- The same source: a 2022 analysis found "more than 50% of incidents were attributed to code changes and the deployment of config changes." Ads Manager had "100 SEVs, including seven downtime SEVs" in H1 2021. Investigation tooling (Event Isolation) "filters out 80% of the uninteresting events" and correlated with roughly a 50% MTTR drop for critical alerts. (same URL)
- UNVERIFIED: exact SEV0 to SEV4 definitions. No Meta-authored source publishes the rubric. Generic "SEV0 = 100% of users / critical function" tables online are vendor content, not Meta. Don't present them as Meta's.
- SEV stands for "Site Event": the SREcon16 EU talk "Incident Response @ FB, Facebook's SEV Process" (Gareth Eason, Facebook) describes "the Site Event (SEV) Process", covering "Incident Triage to Remediation." The abstract itself is locked. https://www.usenix.org/conference/srecon16europe/program/session/track-1e-incident-management

### SEV culture and SEV review

- The @Scale 2022 talk "Meta's SEV culture" (Joe Gasperetti, Nick Egebo) opens with "Would you believe us if we said the more SEVs we have, the more reliable we are?" and says Meta encourages "a 'culture of SEVs' from the very first day an engineer arrives." In practice: declaring is cheap and expected, not a mark against you. https://atscaleconference.com/videos/metas-sev-culture-how-todays-sevs-create-tomorrows-reliability/
- Ex-Meta engineer's account (secondary but specific): a custom SEV tool is the "single source of truth for the SEV" (status updates, notifications, escalation calls, timeline, report). The report covers Overview, Impact, Root Cause (with code pointers), and a timeline with fixed milestones: **Incident Start, Detection, Escalation, Mitigation, Remediation, Close** (Close = all follow-ups done). High-impact SEVs go to recurring "SEV Reviews," compared to code review: company-wide for the worst, team-level for the rest. Attendees: SEV Owner (point of contact, usually domain owner), SEV Experts (incident-response and domain experts who run the meeting), relevant stakeholders. "Blameless post-mortems are table stakes." https://hamy.xyz/blog/2024-02_meta-postmortem
- Maurer (primary): "Nobody has been fired because an incident he or she caused came under review. The goal of the review is to understand what happened, remediate situations that allowed the incident to happen, and put safety mechanisms in place to reduce the impact of future incidents." https://queue.acm.org/detail.cfm?id=2839461 (read via archive.org snapshot, ACM blocks bots)

### IMOC

- UNVERIFIED as Meta-specific. "IMOC" is confirmed at Atlassian: "a global catch-all roster of major incident managers known as 'incident manager on call' or IMOC," paged automatically by a Jira webhook when a major incident is filed. https://www.atlassian.com/incident-management/handbook/incident-response
- Gremlin's high-severity program tutorial pairs IMOC with a TLOC (Tech Lead On-Call), a 24/7 IMOC rotation, auto-paging the primary IMOC for SEV0. Not attributed to Meta. https://www.gremlin.com/community/tutorials/how-to-establish-a-high-severity-incident-management-program
- Skill design implication: split "who coordinates" (IMOC/IC) from "who leads the technical fix" (TLOC/Tech Lead). Atlassian uses the same split (Incident Manager vs Tech Lead).

### DERP (primary, verbatim from Maurer, "Fail at Scale", ACM Queue 2015)

"Facebook has developed a methodology called DERP (for detection, escalation, remediation, and prevention) to aid in productive incident reviews."
- **Detection.** "How was the issue detected: alarms, dashboards, user reports?"
- **Escalation.** "Did the right people get involved quickly? Could these people have been brought in via alarms rather than manually?"
- **Remediation.** "What steps were taken to fix the issue? Can these steps be automated?"
- **Prevention.** "What improvements could remove the risk of this type of failure happening again? How could you have failed gracefully, or failed faster to reduce the impact of this failure?"
- "Even if you cannot prevent this type of incident from happening again, you will at least be able to recover faster the next time."
https://queue.acm.org/detail.cfm?id=2839461

### Fail at Scale: failure taxonomy and controls (primary)

"Three Easy Ways to Cause an Incident": rapidly deployed config changes, hard dependencies on core services, increased latency and resource exhaustion. Same URL for all bullets below.

Config safety rules:
- "Make everybody use a common configuration system."
- "Statically validate configuration changes" (Thrift-typed configs).
- "Run a canary." A/B at 1% is not enough because a crash on the servers hosting that 1% hurts everyone, so "Facebook infrastructure automatically tests out new configurations on a small set of servers" first.
- "Hold on to good configurations." On an invalid update, keep the old config and alert: "Running with a stale configuration is generally preferable to returning errors to users."
- "Make it easy to revert." Config is in version control.

Core-service dependencies: "Cache data from core services," "Provide hardened APIs," "Run fire drills" (from single-server fault injection to "manually triggered outages of entire data centers").

Overload controls:
- Controlled Delay (CoDel variant): if the queue hasn't been empty in the last N ms, queue timeout is M ms, else N ms. "A value of 5 milliseconds for M and 100 ms for N tends to work well across a wide set of use cases." Values "tend not to need tuning." Implemented in Wangle.
- Adaptive LIFO: FIFO normally, switch to LIFO when a queue forms, because the oldest request's user has likely given up. Pairs with CoDel.
- Client-side concurrency control: per-service cap on outstanding requests; over the cap, "the request is immediately marked as an error."
- Worked example of resource exhaustion: an experimental service on 1% of users slows from 1 ms to 1 s and eats threads so "requests for the other 99% of users are unable to run."

Incident tooling:
- "What just changed?" is the first question. OpsStream collected changes but got noisy, so tools correlate: on an exception they print "any configuration settings read by that request that have had their values changed recently." Response: revert the config and involve its author.
- Incidents cluster on weekdays; near-zero during Christmas week and peer-review week, evidence that humans changing things cause most incidents.

Configerator / Gatekeeper (SOSP 2015, summary): config change "is treated the same as a code change" with review; canary phases like "in phase 1, test on 20 servers; in phase 2, test in a full cluster with thousands of servers," with health checks vs baseline (e.g. CTR not more than x% lower). Gatekeeper ramps features (employees first) and "the new code can be disabled instantaneously." https://blog.acolyer.org/2015/10/16/holistic-configuration-management-at-facebook/ ; paper PDF https://web.eecs.utk.edu/~qcao1/cs560/papers/holistic.pdf

### October 4, 2021 outage (primary)

https://engineering.fb.com/2021/10/05/networking-traffic/outage-details/
- Trigger: a maintenance command to assess backbone capacity took down all backbone links; "a bug in that audit tool prevented it from properly stopping the command." Edge DNS servers then withdrew BGP routes because they couldn't reach data centers: "our DNS servers became unreachable even though they were still operational."
- Recovery blockers: "Our primary and out-of-band network access was down," so engineers went on-site; hardware is "designed to be difficult to modify even when you have physical access"; DNS loss broke internal diagnostic tools. Meta explicitly accepted the tradeoff: "greatly increased day-to-day security vs. a slower recovery from a hopefully rare event like this."
- Careful restart: power draw had dropped by tens of megawatts and "suddenly reversing such a dip in power consumption could put everything from electrical systems to caches at risk," so services came back in stages.
- Storm drills ("taking a service, data center, or entire region offline") gave them the muscle memory; they had never drilled a global backbone loss.

Process lessons for the skill: (1) verify the out-of-band path exists and does not share fate with the thing that's down; (2) safety audits on dangerous commands are themselves a failure point; (3) plan the ramp-up after recovery, because a thundering herd can cause a second outage; (4) incident tooling must not depend on the production path (also AWS S3 2017, Cloudflare 2025 below).

## 2. PagerDuty Incident Response (now docs.pagerduty.com)

response.pagerduty.com 301s to https://docs.pagerduty.com/ops-guides/incident-response-guide/

### Severity

https://docs.pagerduty.com/ops-guides/incident-response-guide/severity-levels
- SEV-1: "Critical issue that warrants public notification and liaison with executive teams." SEV-2: "Critical system issue actively impacting many customers' ability to use the product." SEV-3: "Stability or minor customer-impacting issues that require immediate attention from service owners" (includes "no remaining redundancy" and "likely to become SEV-2 if ignored"). SEV-4: minor, needs action, no customer impact. SEV-5: cosmetic, Jira ticket.
- SEV-2 and above are major incidents and get an IC (`!ic page`).
- If unsure, "treat it as the higher one."
- "During an incident is not the time to discuss or litigate severities." Review in the postmortem.

### Roles

https://docs.pagerduty.com/ops-guides/incident-response-guide/different-roles
- IC: "single source of truth of what is currently happening"; "Delegate all repair actions, the Incident Commander is NOT a resolver."
- Deputy: "not a shadow"; a "hot standby" IC; manages the call and removes people when told.
- Scribe: records the call, notes data, events, actions in Slack as they happen.
- SME: owns a component; reports Condition (healthy or not), Actions, Needs.
- Customer Liaison: drafts and posts public messages, only with IC approval.
- Internal Liaison: pages others on IC instruction, fields stakeholder questions "to keep the primary call distraction free."

### IC call mechanics (verbatim)

https://docs.pagerduty.com/ops-guides/incident-response-guide/incident-commander
- Open: "This is [NAME], I am the Incident Commander for this call." If none: "Is there an IC on the call?"
- Decide: "Making the 'wrong' decision is better than making no decision." "Their decisions made as commander are final."
- Poll: "Are there any strong objections to this plan?" then "Hearing no objections, we are proceeding with this proposal." Asking for *strong* objections avoids crosstalk.
- Task: one named person, a timebox in minutes, confirm understanding. "Never say 'Can someone...' as this leads to the bystander effect." Track the timer (Deputy helps) and follow up when it expires.
- Page: "Deputy, can you go ahead and page the [X] on-call please."
- Lull: "While we wait for [X], here's an update of our current situation." Then "Are there any additional actions or proposals from anyone else at this time?"
- IC does not act: "You should not be performing any actions or remediations, checking graphs, or investigating logs."
- Handoff: brief incoming IC out of band first, then "Everyone on the call, be advised, at this time I am handing over command to [X]." "The arrival of a more qualified person does NOT necessarily mean a change in incident command."
- Disruption: "You're being disruptive. Please stop, or I will have to remove you from the call." Close: "Ok everyone, we're ending the call at this time."

### During-incident flow

https://docs.pagerduty.com/ops-guides/incident-response-guide/during-an-incident
1. Announce IC, name Deputy and Scribe on call and in Slack.
2. Check obvious causes (recent deploy, traffic spike), delegate investigation.
3. Choose repair actions (roll back, rolling restart, gather forensics) and delegate.
4. Decide on public comms: "If in doubt, post it out."
5. Watch span of control; split sub-teams.
6. Declare over, end call, move non-urgent talk to Slack, schedule postmortem.
- SMEs: "do not follow any actions unless told to do so!"
- Internal Liaison updates execs "about every 30 minutes" with @here: "Keep it short and to the point."
- "Never hesitate to page the IC."

### Anti-patterns (verbatim headings, selected)

https://docs.pagerduty.com/ops-guides/incident-response-guide/anti-patterns
- "Too frequent status updates": "every 20-30 minutes during a major incident is a typical cadence that works."
- "Assuming silence means no progress."
- "Hesitating to escalate": "Never hesitate to escalate." (3am rule: page someone more knowledgeable, but don't page everyone.)
- "Discussing process and policy decisions during the incident call."
- "Trying to take on multiple roles": "You cannot take on another role at the same time as being an Incident Commander."
- "Trying to be a hero": "Don't try to solve everything yourself."
- "Forcing everyone to stay on the call": ask people to leave when not needed.
- "Requiring Incident Commanders to have deep technical knowledge."

### Customer comms

https://docs.pagerduty.com/ops-guides/incident-response-guide/customer-liaison
- Phrases by phase: "We are aware of an incident...", "We are investigating delayed notifications...", "A fix has been applied and is currently being deployed...", "The issue has been resolved..."
- Prepare a default initial message ahead of time. Every message: draft, IC approves, publish; re-check with IC before posting since state may have moved.
- Do: describe customer-visible symptom, admit fault, give workarounds. Don't: give ETAs (the "in 10 minutes" example), use internal system names, post without IC approval.

## 3. Other playbooks: distinctive mechanics only

### Atlassian (primary)

https://www.atlassian.com/incident-management/handbook/incident-response
- Ten steps: detect, raise, open comms, assess, send initial comms, escalate, delegate, send follow-up comms, review, resolve.
- Incident ticket key (e.g. HOT-1234) names the Slack channel and appears in every page and comms message. IM assigns the ticket to themselves: "it's very important to be clear who's in charge, so we're pretty strict about making sure this field is accurate." IM sets personal chat status to the key.
- Channel topic: summary + severity, who holds which role, links to ticket, video bridge, "incident state document."
- State doc tracks changes as "who changed what, when, how, why, how to revert."
- Assess questions: impact on customers? what are they seeing? how many? when did it start? how many support cases? other factors (Twitter, security, data loss)? Note whether start time matches a deploy so it can be rolled back.
- Severity: 1 critical (e.g. data loss), 2 major (core function like git push impacted), 3 minor (usable degradation). Sev 1-2 page; Sev 3 goes to business hours.
- Initial comms templates: internal "We are investigating an incident affecting <product>"; external "We are investigating issues with <product>".
- Follow-up internal comms format: 1-2 sentence summary, "Current Status" 2-4 bullets, "Next Steps" 2-4 bullets, when and where next update lands. Checklist: actual impact, how many affected, root cause if known, ETA if known, next update. Say "the root cause is currently unknown" rather than omit it. External: 1-2 sentences.
- Review loop: observe, develop theories, develop experiments, repeat. IM asks: "Are we making changes intentionally and carefully? Do we know what changes we're making?" IM watches fatigue (hours awake, hours on incident) and plans handovers.
- Resolved = "current or imminent business impact has ended." Track start, detect, end-of-impact to compute TTD and TTR.

### Google SRE (primary)

https://sre.google/sre-book/managing-incidents/
- Declare if any is true: "Do you need to involve a second team in fixing the problem?" "Is the outage visible to customers?" "Is the issue unsolved even after an hour's concentrated analysis?"
- "It is better to declare an incident early and then find a simple fix and close out the incident."
- Roles: Incident Command, Operations (Ops lead), Communication, Planning (tracks drift from normal so it can be reverted).
- "The operations team should be the only group modifying the system during an incident." (This is the closest primary source to a change freeze during an incident.)
- Handoff: "You're now the incident commander, okay?" and don't leave until firmly acknowledged.
https://sre.google/workbook/incident-response/
- 3Cs: coordinate, communicate, control. "Google always aims to first stop the impact of an incident, and then find the root cause." Principles include "Declare incidents early and often." IC holds every role not yet delegated.

### Slack (primary blog plus talk/interview)

- Process modeled on FEMA ICS (2018). IC "is not hands-on-keyboard." `/assemble` pages responders. Status reports use **CAN: Conditions, Actions, Needs**. Phases: mitigate first ("Typically, mitigations are temporary"; repair is the long-term fix), then IC declares "Under Control," then "All Clear." Fallback comms if Slack itself is down: company email with runbook links. https://slack.engineering/all-hands-on-deck/
- IC rotation is follow-the-sun, ~6 hour shifts; IC gets a briefing from the pager, sets severity, then declares. https://incident.io/blog/interview-with-colm-doyle-slack
- Incident review is run by an engineering manager, not the IC. https://www.usenix.net/system/files/srecon21_slides_chapman.pdf

### Monzo (primary)

https://monzo.com/blog/2019/07/08/how-we-respond-to-incidents
- `/incident` posts to #incidents with a live doc; a button spins up a dedicated channel. `@incident lead`, `@incident escalate`, `@incident summary`, `@incident impact`.
- Severity: critical, major, minor, trivial. Set within ~15 minutes; the bot nags every 15 minutes until set.
- Status page used "liberally," even for partial impact; regulator comms team notified automatically.

### incident.io guide (vendor, but concrete)

- "3-5 severity levels." "If you're spending any amount of time deliberating, pick the more severe level." "Severities do not need to be fixed throughout the lifetime on the incident." Keep both original and updated severity. Example objective threshold: "Any financial loss above £100K is a Critical incident." https://incident.io/guide/foundations/severities
- Only required role is Incident Lead; "Roles should only be used for vital responsibilities that need to be attributed to a single person." Small incidents: lead "can be much more hands-on"; large: coordinator only. https://incident.io/guide/foundations/roles
- Updates: plain language, impact, what we're doing, when next update lands, "few minutes" vs "few hours" fix; "one-to-many push comms." https://incident.io/guide/response/communicating-within-your-organization

### Honeycomb (primary)

https://www.honeycomb.io/blog/incident-response-at-honeycomb
- Deliberately no rigid ICS or strict severity rules; Jeli bot makes channels, minimal roles.
- Announce an action before taking it. Side investigations go in threads; bring findings back with "also send to #channel"; if a thread gets deep, spin off a subchannel or call.
- Check load: "is anyone else overwhelmed right now?" "Escalation is always fine."

### Cloudflare (primary)

- Postmortem shape: summary with ownership up top, "The outage," technical how-it-broke, "Remediation and follow-up steps," then a timeline table with columns Time (UTC) | Status | Description. Ownership language: "We know we let you down today." https://blog.cloudflare.com/18-november-2025-outage/
- Misdiagnosis worth teaching: fluctuating errors plus a coincidental status page outage made responders suspect "a hyper-scale DDoS attack." Lesson: hold attack hypotheses against change hypotheses; coincidences happen.
- Remediation themes: treat internally generated config "the same way we would for user-generated input," "more global kill switches," stop core dumps from exhausting resources. (same URL)
- Code Orange: config to follow Health Mediated Deployment (employees first, then increasing percentages, auto rollback "If any step fails"); validated defaults so bad config fails open; review "break glass procedures"; remove circular dependencies. https://blog.cloudflare.com/fail-small-resilience-plan/

### GitHub

- Monthly availability report, first Wednesday of the month, summarizing incidents that degraded service. https://github.blog/news-insights/company-news/introducing-the-github-availability-report/
- UNVERIFIED: internal declaration criteria and status-color thresholds; nothing primary found.

### Rootly, FireHydrant (vendor, thin)

- Rootly: IC, not the reporter, sets severity "in the first few minutes and changes it as facts come in." https://rootly.com/blog/the-most-common-mistakes-in-incident-management . Playbooks: short first-action checklist per failure mode, steps assigned to roles not names. https://docs.rootly.com/incident-best-practices
- FireHydrant: declarer often auto-becomes commander; allows a "triage" severity when unknown. https://docs.firehydrant.com/docs/responder-guide . Its comms post is generic; skip.

## 4. Cross-cutting: severity, declaration, comms, war room, handoff

- **Declare early, downgrade freely.** Google: "declare early and often." PagerDuty: assume the higher severity. incident.io: pick more severe, re-categorize later. Meta: SEVs are a culture, more SEVs means more reliable. All agree on over-declaring.
- **Objective triggers beat judgment.** Google's three questions; incident.io's money threshold; PagerDuty's "no remaining redundancy" counts as SEV-3.
- **Comms cadence.** Major incident: 20-30 min (PagerDuty anti-patterns), execs ~30 min (PagerDuty during-incident). Always state next-update time (Atlassian, incident.io). Monzo sets severity within 15 min. First public post: "If in doubt, post it out."
- **War room.** One channel named for the incident key, topic holds roles and links (Atlassian). One IC, named, visibly assigned. Threads for side quests, results pulled back to main channel (Honeycomb). Video plus chat: video for shared picture, chat for timestamped record (Atlassian). Narrate actions in channel "even if it looks like people are talking to themselves" (Atlassian). Out-of-band fallback when chat itself is down (Slack email fallback).
- **Escalation.** "Never hesitate to escalate" but page the specific on-call, not everyone (PagerDuty). Ask "Could these people have been brought in via alarms rather than manually?" in review (DERP).
- **Handoff / follow-the-sun.** Brief out of band, announce on the bridge, new IC re-introduces (PagerDuty). Explicit verbal acknowledgment (Google). IM tracks hours awake and pre-plans replacements (Atlassian). Slack runs follow-the-sun IC shifts (~6h).
- **Status reports.** CAN (Conditions, Actions, Needs) from Slack; PagerDuty SMEs also report Condition/Actions/Needs. Atlassian's Current Status / Next Steps / next-update format.

## 5. Remediation safety

- **Mitigate before root cause.** "First stop the impact... then find the root cause" (Google workbook). Measure "time to mitigate," not "time to fix" (Mace). https://www.oreilly.com/content/generic-mitigations/
- **Generic mitigations menu (Mace):** Rollback, Data rollback, Degrade, Upsize, Block list, Drain, Quarantine. "You don't need to fully understand your outage to use it." Warnings: "Far too many think they have safe rollbacks, only to learn otherwise during an outage"; "Attempts to create a new degradation mechanism while your system burns will always bite you"; drain is "nonsense" for zone-pinned users. Add feature-flag / kill switch (Gatekeeper, Cloudflare kill switches).
- **Rollback vs roll forward (Google CRE, primary):** "rolls back first and investigates the problem second." Against roll-forward: "a hastily deployed roll-forward fix either fails to fix the original problem, or indeed makes things worse... you're taking yourself further from a known-good state." Exception: schema changes, handled up front with v+1 (schema-tolerant, feature-free), then schema, then v+2, so binaries stay rollback-safe. If a rollback breaks, roll forward only to remove the breakage. Practice rollbacks if none in "a few weeks." https://cloud.google.com/blog/products/gcp/reliable-releases-and-rollbacks-cre-life-lessons/ . Meta agrees in spirit: "Make it easy to revert" and revert the recently changed config first (Maurer).
- **Change freeze during incident.** No source names a formal freeze. Closest: Google "The operations team should be the only group modifying the system during an incident"; PagerDuty SMEs act only when told; Atlassian state doc logs every change with how to revert. Cloudflare's "Code Orange" paused other work, not prod changes. Skill rule to infer: during an active incident, only IC-assigned changes land; everything else holds.
- **Two-person / peer check.** No primary source found that mandates a two-person rule for incident mitigations (UNVERIFIED as an industry standard). Evidence for why it matters: GitLab 2017, an engineer wiped the PostgreSQL directory "errantly thinking they were doing so on the secondary"; fix focus was "making it more obvious as to what host you're using." https://about.gitlab.com/blog/postmortem-of-database-outage-of-january-31/ . AWS S3 2017: "one of the inputs to the command was entered incorrectly"; tool now removes capacity "more slowly" and blocks going under minimum capacity. https://aws.amazon.com/message/41926/ . Meta 2021: the audit tool meant to stop the dangerous command had a bug. Reasonable skill rule: read-back of target host/scope and IC acknowledgment before any destructive or fleet-wide action ("announce an action before taking it," Honeycomb).
- **Recovery ramp.** Bring load back in stages (Meta 2021), restarts with safety checks take longer than expected (AWS S3), status page / tooling must not depend on the broken system (AWS S3 SHD depended on S3; Cloudflare status page coincidence).

## Where sources disagree

- **Does the IC touch keyboards?** PagerDuty and Slack: never ("NOT a resolver," "not hands-on-keyboard"). incident.io: small incidents, lead can be hands-on. Honeycomb: no formal IC training, IC is a hat. Google: IC holds every undelegated role. Suggest: scale-dependent; at SEV-2+ the IC never executes.
- **Changing severity mid-incident.** PagerDuty: don't discuss severity on the call, settle it in the postmortem. Atlassian, incident.io, Rootly: adjust as facts arrive; incident.io keeps both values. Reconcile: IC changes it unilaterally, no debate.
- **ETAs in comms.** PagerDuty: don't estimate resolution. Atlassian: include ETA "if there is" one. incident.io: say "few minutes" vs "few hours."
- **Rigid framework vs light touch.** PagerDuty, Slack, Google: ICS-style, defined roles. Honeycomb: deliberately no rigid ICS or strict severity rules. incident.io: minimum roles.
- **Who runs the review.** Slack: an engineering manager, not the IC. Meta: SEV Owner plus SEV Experts run it. Monzo: incident lead writes the report.
- **Security vs recoverability.** Meta accepted slower recovery for stronger physical/network security; Cloudflare is adding break-glass paths. Choose deliberately and drill it.
