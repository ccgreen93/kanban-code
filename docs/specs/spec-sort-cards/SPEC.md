---
id: SPEC-sort-cards
companions: []
sources: []   # GitHub issue ccgreen93/kanban-code#1 (not a file)
---

> **Canonical contract.** This SPEC is the contract for what to build and test. Issue #1 is the source; read it only for background.

# Order cards by priority

## Why

Issue #1 (17 Nov) asks for a board **Sort** menu with seven options, an ascending/descending toggle and a saved choice, so the most important or most stuck work rises to the top. Since then, the Triage view (merged 17 Nov) has started ordering the cards that wait on you by status and wait time. The board data on this Mac (11 Dec) has 31 active cards: none has a priority, none has been dragged into a manual order, and they span 3 projects. So today's order is in practice "last activity, newest first". The one part of the request nothing else covers is **priority**: a card marked Urgent does not move up. This spec covers only that part. Chris cut the other options (see Decisions).

## What changes

- **CAP-1: Priority ranks first in each column.** In every Kanban column and every List-view column section, cards sort by priority, highest first: Urgent, High, Medium, Low, then none (`CardPriority.rank`). Cards with the same priority keep today's order: `Link.sortOrder` (lowest first), then last activity (newest first), then id.
  - **success:** a reducer/state test puts three cards in one column (no priority and newest, Low, Urgent and oldest) and gets Urgent, Low, none. A second test gives two cards the same priority and gets today's order. With no priorities set, every existing ordering test still passes unchanged.
- **CAP-2: Dragging still works.** Dragging a card within a column reorders it among the cards that share its priority. Moving a card to another column works as it does today.
  - **success:** a test reorders two equal-priority cards with `reorderCard` and the new order holds after a rebuild. Moving a card to another column still clears its `sortOrder`, as today.

Where it changes: the column sort in `AppState.rebuildCards` (`Sources/KanbanCodeCore/UseCases/BoardStore.swift`, around lines 695–717; the issue says line 645, which is out of date). Add priority to `sortKeys` as the first key. `reorderCard` (around line 1458, not 1345) reads the order shown on screen, so it should need no change. List-view column sections are built from `cardsByColumn` (`SidebarLayout.sections`), so they follow without separate work.

## Constraints

- Sort keys stay cheap and are computed in `rebuildCards` by index, as they are now. Do not use status or clock-based keys: `statusTone(at:)` depends on the current time, and a card's place must not change unless the card changes.
- Add no new synced `Link` fields. `priority` and `sortOrder` already sync through `LinkSync`.
- Must work the same whether or not the Strict/Free placement toggle exists. Its removal is on hold, so do not depend on it either way.

## Out of scope

- A Sort menu, the other sort options in the issue (Status, Last activity, Created, Name, Project), an ascending/descending toggle and a saved sort setting.
- Group-by (sections by priority or project).
- The order of the Pinned, Agents and Live sections and of the Triage queue. Subagent rows stay under their parent in their current order.
- Sorting in the iOS app or the remote API.

## How to check it works

- `swift test`: the new cases from CAP-1 and CAP-2 pass, and the existing sort and sidebar tests (including `SidebarLayoutTests`) pass unchanged.
- In the app: set a card low in a busy column to Urgent from its menu. It moves to the top of that column in Kanban and List. Set it back to none and it returns to its place by activity.

## Assumptions

- The spec lives at `docs/specs/spec-sort-cards/`. There was no earlier spec location in this repo, and `specs/` holds the BDD feature files.

## Decisions

Chris decided on 25 Dec. No questions are open.

1. **Priority always ranks first, with no Sort menu.** Chris picked this. The choice also settles question 2 of the first draft: priority is the only sort key added.
2. **A card dropped above a higher priority** stays among the cards of its own priority, at the top of them. Its priority does not change. This needs no drop-target code.
3. **The Pinned, Agents and Live sections** keep their own order.

Decisions 2 and 3 were my recommendations. The card Chris answered said they would stand unless he replied, and he did not.
