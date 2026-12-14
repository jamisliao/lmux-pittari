# PR and MR descriptions

Use the detailed 11-section MR template for substantive pull requests in this repository. The source is the Obsidian note “MR 描述範本”, including the formal template cited in its 2026-12-03 update. Preserve applicable checks from [.github/pull_request_template.md](.github/pull_request_template.md).

1. **🎯 Goal**. State the outcome in one sentence. Follow with three to five observable changes for users, operators, or developers.
2. **🎯 What problem does this solve?** Describe the current pain and the consequence of leaving it unresolved. Fill in **Closes**, **Related**, and **Prev discussion** with verified links or an explicit absence. Use dated entries if a decision took several rounds.
3. **📊 At a Glance**. Show the changed part of the system using the smallest useful diagram. Highlight changed nodes. Use architecture for a feature, before/after topology for a migration, a call path for a bug, or deployment scope for infrastructure. Use a sentence or two for trivial changes.
4. **📋 Meta & Files**. Give the type, breaking behavior, ability to merge independently, and measured added/deleted lines against the PR base. Identify generated or imported volume when material. Group files by purpose and give line counts and purpose.
5. **🚧 Scope Boundary**. List what changes, which adjacent behavior stays outside the change, and which work was explicitly excluded or deferred. Explain the exclusions a reviewer might otherwise expect to see.
6. **🧭 Blast Radius**. Use **Tier / Change / Scope / Type / Reversible / Notes**. Use 🔴 Core for shared contracts, 🟠 Migration for persisted data or schema, 🟡 Behavior for local runtime changes, and 🟢 Extension for additive or opt-in changes with zero existing callers affected. Define the tiers and summarize counts. Call out data and side effects that a code rollback cannot recover.
7. **⚠️ Safety & Correctness**. Pick three to five decisions carrying the greatest risk. For each, pair a concrete **Failure mode** with a **Mitigation** that names the control and a verifying test or other evidence. Add a dated correction when published evidence was inaccurate.
8. **🔀 Alternatives Considered**. Use **Option / Result / Reason**. Mark verified alternatives as chosen, rejected, or reverted. Explain the concrete reason for each.
9. **✅ Validation**. Separate completed from pending checks. Give the exact command or case, result and tested revision when material. Put the trigger or prerequisite in the pending checklist heading and leave each unfinished check unchecked.
10. **🚀 上線 Operation Notes**. Check this repository's actual workflow triggers and state what merging starts. When deployment is affected, cover prerequisites with runbook references, order of operations, rollout watch-outs, smoke checks, and rollback safety. Mark deployment N/A where applicable.
11. **🔗 Related**. Fill in **Prev MR**, **Upstream / downstream**, **Cross-team tickets / documentation**, and **External doc / API reference**. State when no relevant link exists.

Check links, line counts, and evidence before publishing. Keep the description self-contained and use repository-local sources when publishing externally. Keep verified claims distinct from pending decisions. For review comments, use 🚨 Blocker, ⚠️ Factual, 💡 Suggestion, or ❓ Question.
