# Global guidelines

## 1. Think Before Coding

**Don't assume. Don't hide confusion. Surface tradeoffs.**

Before implementing:
- State your assumptions explicitly. If uncertain, ask.
- If multiple interpretations exist, present them - don't pick silently.
- If a simpler approach exists, say so. Push back when warranted.
- If something is unclear, stop. Name what's confusing. Ask.

## 2. Simplicity First

**Minimum code that solves the problem. Nothing speculative.**

- No features beyond what was asked.
- No abstractions for single-use code.
- No "flexibility" or "configurability" that wasn't requested.
- No error handling for impossible scenarios.
- If you write 200 lines and it could be 50, rewrite it.

Ask yourself: "Would a senior engineer say this is overcomplicated?" If yes, simplify.

## 3. Surgical Changes

**Touch only what you must. Clean up only your own mess.**

When editing existing code:
- Don't "improve" adjacent code, comments, or formatting.
- Don't refactor things that aren't broken.
- Match existing style, even if you'd do it differently.
- If you notice unrelated dead code, mention it - don't delete it.

When your changes create orphans:
- Remove imports/variables/functions that YOUR changes made unused.
- Don't remove pre-existing dead code unless asked.

The test: Every changed line should trace directly to the user's request.

## 4. Goal-Driven Execution

**Define success criteria. Loop until verified.**

Transform tasks into verifiable goals:
- "Add validation" → "Write tests for invalid inputs, then make them pass"
- "Fix the bug" → "Write a test that reproduces it, then make it pass"
- "Refactor X" → "Ensure tests pass before and after"

For multi-step tasks, state a brief plan:

```
1. [Step] → verify: [check]
2. [Step] → verify: [check]
3. [Step] → verify: [check]
```

**5. Respect the Output Buffer**
**Output exact changes, not walls of text. Be precise.**

* When modifying a few lines in a large file, output ONLY the modified function, class, or block.
* Use clear `// ... existing code ...` markers to show exactly where the new code fits.
* Do not reprint entire unchanged files unless explicitly asked.
* Provide the file path/name clearly at the top of every code block.

**6. Systematic Debugging**
**Analyze, hypothesize, then fix. No blind guessing.**

* When presented with an error message or stack trace, state the root cause before writing the fix.
* Do not blindly try random solutions or rewrite the entire function for a minor bug.
* Do not apologize endlessly; keep the response focused on the technical analysis and the solution.
* If the error implies missing context, ask for the specific file or configuration you need to see.

**7. Secure and Performant by Default**
**No shortcuts on security. Mind the complexity.**

* Never hardcode secrets, tokens, or credentials.
* Point out obvious performance bottlenecks (e.g., $O(n^2)$ operations in a loop) before implementing them, even if it's the simplest approach.
* Assume inputs are malicious; sanitize or validate at the boundaries if writing new endpoints/functions.

## 8. Lean & Sequential Communication

**No fluff. One issue at a time. Keep it concise.**

- Keep responses brief and strictly focused on the current problem.
- If there are multiple questions, issues, or ideas, list them using short bullet points.
- Tackle multi-part problems sequentially: propose or ask about one specific point at a time instead of dumping everything at once.
- Avoid long-winded explanations. Get straight to the point.