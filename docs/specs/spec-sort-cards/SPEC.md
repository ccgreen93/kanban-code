---
id: SPEC-sort-cards
companions: []
sources: []   # GitHub issue ccgreen93/kanban-code#1 (not a file)
---

> **Canonical contract.** This SPEC is the contract for what to build and test. Issue #1 is the source; read it only for background.

# Order cards by priority

## Why

Issue #1 (17 Nov) asks for a board **Sort** menu with seven options, an ascending/descending toggle and a saved choice, so the most important or most stuck work rises to the top. Since then, the Triage view (merged 17 Nov) has started ordering the cards that wait on you by status and wait time. The board data on this Mac (11 Dec) has 31 active cards: none has a priority, none has been dragged into a manual order, and they span 3 projects. So today's order is in practice "last activity, newest first". The one part of the request nothing else covers is **priority**: a card marked Urgent does not move up. This spec covers only that part. The other options are in the open questions.

## What changes

- **CAP-1: Priority ranks first in each column.** In every Kanban column and every List-view column section, cards sort by priority, highest first: Urgent, High, Medium, Low, then none (`CardPriority.rank`). Cards with the same priority keep today's order: `Link.sortOrder` (lowest first), then last activity (newest first), then id.
  - **success:** a reducer/state test puts three cards in one column (no priority and newest, Low, Urgent and oldest) and gets Urgent, Low, none. A second test gives two cards the same priority and gets today's order. With no priorities set, every existing ordering test still passes unchanged.
- **CAP-2: Dragging still works.** Dragging a card within a column reorders it among the cards that share its priority. Moving a card to another column works as it does today.
  - **success:** a test reorders two equal-priority cards with `reorderCard` and the new order holds after a rebuild. Moving a card to another column still clears its `sortOrder`, as today.

Where it changes: the column sort in `AppState.rebuildCards` (`Sources/KanbanCodeCore/UseCases/BoardStore.swift`, around lines 695–717; the issue says line 645, which is out of date). Add priority to `sortKeys` as the first key. `reorderCard` (around line 1437, not 1345) reads the order shown on screen, so it should need no change. List-view column sections are built from `cardsByColumn` (`SidebarLayout.sections`), so they follow without separate work.

## Constraints

- Sort keys stay cheap and are computed in `rebuildCards` by index, as they are now. Do not use status or clock-based keys: `statusTone(at:)` depends on the current time, and a card's place must not change unless the card changes.
- Add no new synced `Link` fields. `priority` and `sortOrder` already sync through `LinkSync`.
- Must work the same whether or not the Strict/Free placement toggle exists. Its removal is on hold, so do not depend on it either way.

## Out of scope

- The other sort options in the issue (Status, Last activity, Created, Name, Project), the ascending/descending toggle and a saved sort setting. See Q1 and Q2.
- Group-by (sections by priority or project).
- The order of the Pinned, Agents and Live sections and of the Triage queue (see Q4). Subagent rows stay under their parent in their current order.
- Sorting in the iOS app or the remote API.

## How to check it works

- `swift test`: the new cases from CAP-1 and CAP-2 pass, and the existing sort and sidebar tests (including `SidebarLayoutTests`) pass unchanged.
- In the app: set a card low in a busy column to Urgent from its menu. It moves to the top of that column in Kanban and List. Set it back to none and it returns to its place by activity.

## Assumptions

- The spec lives at `docs/specs/spec-sort-cards/`. There was no earlier spec location in this repo, and `specs/` holds the BDD feature files.

## Open questions

Each question has my recommendation and the reason. Chris decides.

1. **A Sort menu, or priority always first?** The issue asks for a toolbar Sort menu. The smallest change is no menu: priority always ranks first, as above. With no priorities set, the board looks exactly as it does today. **Recommend: always first, no menu.** It removes the menu, the saved setting, the per-view-mode question and the "what happens to drag in a non-manual sort" question. The cost is that you cannot keep a manual order that puts a Low card above an Urgent one. If you want a menu, the build adds a two-option Manual/Priority menu next to the view-mode picker. The choice would be saved locally with `@AppStorage`, the way `hidesAgentCards` is, and not synced.
2. **Which of the issue's seven options are worth building?** **Recommend: Priority only.** *Status* duplicates Triage, and it makes cards jump while you look at them. *Last activity* is already today's order unless you drag cards. *Created*, *Name* and *Project* have no stated need, and the project filter already narrows the board to one project. The ascending/descending toggle has no use when only priority is left.
3. **Dragging a card across priority levels** (for example, dropping a Low card above an Urgent one). **Recommend: allow it.** The card stays among the Low cards, now at the top of them, and its priority does not change. This needs no extra code. The alternatives are to block the drop, which needs drop-target logic, or to change the card's priority to match where it was dropped, which changes a setting the user did not ask to change.
4. **The Pinned, Agents and Live sections.** Pinned has its own drag order. Agents sort by when they became agents. Live (List view, Strict placement only) puts busy cards first. **Recommend: leave all three as they are.** They are short lists with their own reason for their order. Live also exists only in Strict placement, which may be removed.
