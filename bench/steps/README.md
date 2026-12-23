# Step checks

## Local control loop

Run `scripts/test.sh` and `bench/steps/local.sh` from the project root on a Mac with the project SDK.
These checks do not capture the desktop, send input or call a model. The replay alternates nine
pairs of synthetic frames with 80 ms of response time after execution. It measures the time from
the end of execution until the screen is settled and checks that every trial preserves the 120 ms
quiet period. A separate wait test changes a frame after 60 ms with a 500 ms timeout. These numbers
cover local scheduling only. Voice, model inference, execution and screen acquisition are excluded.

Step logs use `settled.ms` for the extra wait after a response and `settled.overlapMs` for the time
credited since execution. `wait.woke` records a changed screen.

## Checking outcomes

Run `bench/steps/verify.sh --live` with the Holo credentials configured to send fourteen generated
screens and their paired reference screens to the model. The script never captures the desktop or
executes a click. It compares two outcomes for each of seven goals involving dates, names, settings,
a search result, a conditional action, an action the condition does not govern and a condition to stop.
Each pair uses the same request and proposed claim.
A positive case requires a supported outcome. A negative case may be contradicted or uncertain.
Unavailable verdicts always fail the test. The timer measures the separate verification request.

The app records `verification.kind`, `verification.verdict` and `verification.ms`. Interpret those
times separately from the delay to first action. Visual confirmation depends on the state shown
by the application and cannot prove that a remote change was committed.
