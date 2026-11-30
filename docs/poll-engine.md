# Poll engine

Polls are configuration, not separate apps. `backend/node/src/poll-engine.ts` is the allowlist.

Supported formats are presets of these components: single choice, multiple choice, star rating, numerical scale, ranking, emoji, media choice, text, matrix, and a two-question survey container. Yes/no, Likert, support/oppose, head-to-head, and numerical ranges are single-choice presets.

`polls.format` and `polls.config` store the published configuration. Choice options that have UUID ids are also written to `poll_options` so the existing vote button still works. Structured answers go to `poll_answers` with no user id. `poll_eligibilities` still records that an account voted.

Members can publish the standard formats. Administrators can publish every format from the Polls page. Results stay hidden until the poll closes and at least five responses exist, unless the poll is set to show results after voting. Written answers are counted and not published.

The admin Polls page builds surveys of up to 12 questions. A later question can stay hidden until an earlier option is chosen. Templates and the question bank are saved on the server. Hindi text is stored with the poll and shown when the app calls the list with `lang=hi`. A publish time leaves the poll scheduled until a job opens it. The same job closes polls whose end time has passed.

State participation is a list of states with at least five participants. It does not show how each state answered. CSV export lists answer values without member names and withholds written answers. The website lists open polls at `/polls`.

Aggregates are calculated when a poll is read. Separating who voted from what they chose is not cryptographic anonymity. These figures are not an official public-opinion survey or an election result.
