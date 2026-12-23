# Issue #539: the admin toggle switch and screen readers

## Milestone
M5. Built with #620 in one prose-swift PR.

## ADR Coverage
None needed: a component and its Stimulus controller, both app code.

## Decisions
- `toggle_controller.js#render` sets `aria-checked` on the switch, a
  deliberate divergence from Prose's controller. The README lists it.
- The label gets the id `<name>-label` and the switch `aria-labelledby` it.
  The label still has no `for`, which would flip the checkbox twice (#447).

## Files to Touch
In prose-swift: `app/views/components/admin/toggle.html`,
`app/javascript/controllers/toggle_controller.js`, `README.md`,
`Tests/AppTests/AdminSettingsTests.swift`.

## Order of Operations
Template, controller, test, README, then the browser check.

## Test Strategy
A rendered-markup test for the name and for the initial `aria-checked`, on
and off. The live state has no JS test harness, so it is checked by hand in a
browser, clicking the switch and its label, and recorded in the PR.

## Non-Goals
Any other change to the toggle or a JS test harness.

## Complexity Assessment
Low, as labelled.
