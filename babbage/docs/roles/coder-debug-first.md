# Investigate Before Fixing

Enter this branch when the Dispatch Brief supplies `Investigation Scope`. Start before
editing in [Workflow step 1, Implement, Verify and Commit](coder.md#1-implement-verify-and-commit).
Use the investigation scope as the initial allowed edit list and read within it without reporting first.
Add only Tower-approved **edit** expansions to the allowed edit list and notify reviewers (Tower-approved extra
read-only investigation paths never grant edit rights). Verify the Ticket's clues by reproducing
the defect. Follow the target repository's Track declaration if it sets a different step order.

1. Run the reported scenario at `base SHA` in a clean worktree.
   - **Scenario ran without the symptom.** Report the executed SHA, input and observed behavior to Tower, then
     end the task without opening a PR.
   - **Scenario blocked before execution.** Restore prerequisites within the Brief's authorization and retry if
     possible. If still blocked, report the SHA, input or command, missing prerequisite and observed error, and what
     must be restored to retry. Pause until the scenario can run. See
     [Investigation Closeout](../pr-closeout-exceptions.md#investigation-closeout).
2. For a Visual Track or visible change, after reproducing the defect, dispatch `Viewer: Baseline Screenshot` at the
   same baseline and in the same scenario. Capture the baseline screenshots using the [Viewer Role](viewer.md).
3. Prefer reusing an existing contract test or a temporary local assertion for a minimal failing reproduction.
   If the test infrastructure cannot cover the case, record the input and the pre-fix observation.
4. If the root cause lies outside the allowed edit list (including inside an extra read-only investigation file),
   request an edit scope expansion under [Coder Boundaries](coder.md#boundaries), item 1. When fixes differ in
   user-visible behavior and the repository spec leaves the choice open, stop, report the differences and your
   recommendation, and resume after approval.
   Implement the fix in Workflow step 1. Use the same input to verify it passes or compare observations before
   and after the fix. Keep only assertions that reuse an existing suite and protect an enduring public contract.
   Remove one-off reproduction fixtures before committing.

After verifying the fix, return to Workflow step 1, pass the Iteration Check and commit.
