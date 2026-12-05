# M6 — Select a built-in input source for native QA

Branch: `docs/m6-native-input-qa`.

A dedicated desktop QA runner may select the required, already enabled Apple
input source before a native keyboard run, verify the source and focus before
sending keys, and restore the user's original source afterward. A run uses one
source throughout. If verification fails or the user changes sources, stop
sending keys. The App, ordinary smoke tests and general desktop tools gain no
input-source access. No runner may enable or disable input sources, request
permissions or test with a third-party input method.

Align the repository instructions, SPEC and input QA matrix. Verify that only
documentation changes and the existing input and signing guards remain intact.
Obtain independent review of the final commit.
