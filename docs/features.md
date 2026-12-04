# Employee Voice India — features

Independent Android-first community for people who work in IT in India. Members discuss workplace issues, vote in polls, and can record interest in helping form a future employee organization.

This product is not a government service and it is not a registered trade union. Expressing interest is not membership and it is not a statutory register.

Three surfaces use one API:

| Surface | What it is |
| --- | --- |
| Android app (`mobile/`) | Member experience |
| Admin dashboard (`admin/`) | Staff tools |
| Public pages | Account deletion, sign-in continuation, LinkedIn return, and open polls |

The Android sign-in screen is Gmail only. The API still accepts phone codes, LinkedIn, Auth0, and staff passwords or magic links.

---

## Member app

### Welcome and sign-in

- Welcome explains that the app is independent, not a government service, and not a trade union.
- Continue to sign in, then **Continue with Gmail**.
- Community notice and legal pages (privacy, terms, guidelines, appeals) before or from the account area.
- Session refresh. An expired session returns the member to sign-in.

### Feed and posts

- Home feed of discussions.
- Open a post, read comments, and support a post or a comment (one support each).
- Save and unsave a post.
- Follow and unfollow a member. Followers-only posts.
- Author can edit or delete their own post or comment.
- Report a post, comment, or member, and see reports you filed.
- Appeal a moderation decision.
- Block and unblock a member.
- Posts and comments that contain an email, an Indian mobile number, a 12-digit grouping, or a PAN-shaped string are rejected.

### Composer

- Write a question or a discussion.
- Attach a photo from the gallery or camera.
- Attach a link and preview it.
- Mention people.
- Limit the post to followers, turn replies off, or mark a sensitive workplace experience.
- Schedule publication for one hour later.
- Tag an Indian state.
- Start the composer as a poll.

### Polls

- List and open polls. Vote once. A second vote is rejected.
- Member formats include yes/no, support/oppose, Likert, head-to-head, rating, ranking, emoji, and numerical scales.
- Results stay hidden until the poll is closed and at least five ballots exist, unless the poll is set to show results after voting.
- Written answers are counted and not published.
- Hindi text is shown when the list is requested with `lang=hi`.
- State participation lists states with at least five participants. It does not show how a state answered.
- These figures are not an official survey and not an election result.

### Explore

- Browse places, food, products, and facts.
- Search, filter to your state or all states, and open a state scheme link.

### My state and civic profile

- State screen, including income-tax filing information.
- Constituency match, latest stored election result, candidates, and parliamentary constituency.
- Government schemes and published manifestos and promise statuses.
- Community polls related to that civic view.

### Join us

- Read the organizing-interest consent text.
- Record interest with the current consent version.
- Withdraw that interest without closing the account.

### Referrals

- Personal referral code.
- Share text, and a list of referrals.

### Alerts

- In-app alerts.
- Mark a notification read.
- Preferences for replies, announcements, and poll deadlines.
- A push token can be stored. Push delivery needs Firebase configuration; without it, delivery is a no-op.

### Profile and account

- Personal details, professional details, and location.
- Profile photo upload and removal.
- Employment verification: work-email confirmation or a manual request for a reviewer.
- Activity counts: discussions, comments, polls, saved posts, followers, and following.
- Privacy controls for which profile fields other members can see. `only_me` hides a field.
- Export your data.
- Deactivate the account.
- Request access or deletion. Deletion requires the phrase `delete my account`.
- Sessions: see devices, revoke one session, or revoke every other session.
- Appearance.
- Legal links and support.
- Public account-deletion page at `/account/delete` if the app cannot be used.

### Salary, tax, and personal finance

Calculators run on the phone. Tax slabs can follow rules published by the admin. Labels say they are estimates.

**Salary:** take-home pay, CTC decoder, hike, bonus, overtime, leave encashment, loss of pay, notice buyout, full and final, hourly salary, monthly and annual, arrears, daily wage, inflation-adjusted salary, effective hourly pay, variable pay.

**Tax:** income tax, old versus new regime, monthly TDS, HRA exemption, refund estimate, advance-tax leftover, home-loan tax lines, NPS tax line, rent versus HRA. Professional-tax and filing information screens.

**Benefits:** EPF contribution, EPF maturity, gratuity, NPS, PPF, ESI.

**Personal finance:** EMI, loan affordability, SIP, fixed deposit, recurring deposit, compound and simple interest, inflation, future value, present value, emergency fund, savings goal, CAGR.

**Everyday:** fuel cost, commute cost, work-from-home savings, annual subscriptions.

**Logs stored only on the phone** (no bank connection, no payments):

- Expenses by category.
- Working-hours timer. This is a personal log, not legal overtime and not sent to an employer.
- Leave.
- Salary profile.
- Budget, commute log (typed distance and fare; GPS is off), loans, bills, savings goals, assets.
- Compare offers, tax plan, holidays, reminders, net worth.

---

## Admin dashboard

Staff sign in with email and password, a magic link, or the Auth0 callback. Forgot, reset, and change password are included. Navigation is hidden by role; the API enforces the role on every request.

Roles:

- **Administrator** — every admin route, including settings, roles, audit, announcements, news, referrals, and escalated appeals.
- **Verification reviewer** — members and the verification queue. Revealing evidence writes an audit record.
- **Moderator** — reports that are not escalated, appeals, and polls.

### Overview

- Dashboard.
- Members.
- Locations.
- State scheme links.
- Portal logos.
- App settings: name, logo, icon, and colours used by the admin shell and the app.

### Income tax

- Statistics.
- Articles.
- Calculator rules that the phone calculators can use.

### Elections

- Statistical reports and workbook files.
- Election states.

### Community

- Verification queue.
- Moderation of reports.
- Appeals. Escalated reports and appeals are administrator-only.
- Polls: every format, surveys of up to 12 questions, skip logic, templates, a question bank, Hindi text, a publish time, close time, state participation, and CSV export of answers without member names. Written answers are withheld from the CSV.
- Announcements.
- News desk: RSS and GDELT sources, a fetch that stores headlines rather than full articles, a review queue, publish into the feed, or reject. New sources stay on manual review. Paid news APIs are not enabled. A fetch runs every 30 minutes while the API process is running.
- Referrals.

### Privacy and access

- Consent records, shown masked. No bulk export of organizing interest.
- Privacy requests.
- Staff accounts and allowed domains.
- Audit log.

---

## Public site and API

- Health and database readiness.
- Signup consent and organizing-interest consent text.
- Legal documents: privacy, terms, community guidelines, report and appeal.
- Open polls at `/polls` and a single poll page.
- Account deletion request and confirmation.
- Sign-in continuation page and LinkedIn return page.
- Development mailbox for magic links and phone codes. That route is not registered in production.

Access tokens last 15 minutes. Refresh tokens are stored as a hash, rotated, and reuse of an old refresh token revokes the member's sessions.

Poll ballots are stored without a user id. Separating who voted from what they chose is not cryptographic anonymity.
