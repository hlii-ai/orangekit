<!-- orangekit-catalog: index v1 -->
# Common-feature catalog — how the elements that are there behave

The source of truth for the **behavior specs and acceptance scenarios** of features common to many services (phone number · email · login · back · close ...).
It knows nothing about the stack — the stack-specific component code and test skeletons live in the guide packs' `resources/common-fields.md` · `common-ui.md` (recipes).
This catalog is the basis **when writing the PRD** (read only the items the product has), and it becomes components and tests in the **W0 design-system slice**.

## Principles — three

1. **The input wins.** If the planning document or the design says something different from an item, do what the input says (at the same quality). The catalog fills in only the details the input does not state — the basis is `assumption (default quality bar: <id>)`.
2. **Specify only elements that exist.** The catalog is "how does this element behave", not "does this feature exist". Do not attach an item to an element the product does not have — each item's "What it does not do" is that line. This list is an example, not a limit — basics that are "true whatever the service is" are provided the same way even when not listed, and recorded as `assumption (default quality bar: screen)`. A new screen · menu · data · policy is not a basic but a feature (do not build it).
3. **Build one.** If two or more screens use the same item, every screen uses one component (same look · position · behavior). Do not imitate a native capability (camera · location · permission) with an arbitrary screen.

## When the input collides, `[question]`

- Two inputs disagree (planning document ↔ design, screen ↔ screen) → `[question]` with the side that has more functionality as the recommendation (batched; proceed on the recommendation until answered).
- The input asks for something below the catalog's **safety · accessibility · irreversible-action** floor (e.g. no pasting into the password field, format notices only after submit) → follow the input but raise the risk with a `[question]`.
- The input **narrows the scope** (fixes the country to one, a single login method) → follow the input, no question. Narrowing is the input's right.

## Linking — `Catalog: <id>`

| Where | How |
| --- | --- |
| PRD §3.4 field dictionary F- row | `Catalog: phone` in the `input form` cell (comma-separated for several) — the `used on` screens exist in §3.1 |
| PRD §3.1 screen rows (back · close · tab bar · notification · states) · §3.2 D- rows | `Catalog: back-header` in the `source` · `calls` cell |
| tasks.md "Field components" · "Shared components" tables | 4th column `catalog` (conformance reads only the first three cells) |
| Korean documents | `카탈로그: phone` |

`prd-lint.sh` checks that the id exists and the used-on screens exist. A referenced id that is not in this table, or a used-on screen that is not in the PRD, is a defect.

## Input common (all text-input items)

- Block on input (character class · length · keyboard type · autofill attribute) — do not wait until after submit to say so. Format notices are immediate (under the field · on blur), and the error text is tied to the input (`aria-describedby` · `role=alert`)
- Keep the input after an error and fix only that field. Pasted values are cleaned up on receipt (spaces · hyphens · full-width)
- A disabled button shows its reason or explains it when pressed
- Mobile input text 16px or larger (prevents iOS zoom) · the label is tied to the input · touch target 44px or larger
- The display language is the single PRD `display language`, and copy comes from one dictionary

## Screen common (every screen)

- **Reachable** — when the content is longer than the screen, a person gets to the end with the wheel or a finger drag. Do not lock the scroll of the document · root area (lock it only when a draggable area of its own exists inside, as while a modal is open). Every action on the screen is either visible or reachable by dragging
- **Fit the real screen** — a design frame's dimensions are the size of the picture, not the size of the device. Do not fix height · width to those numbers: what sticks to the top · bottom sticks to the screen edge and the middle grows or scrolls. On a shorter screen the primary button is still reachable and text and images do not overlap
- **The keyboard does not cover** — with the keyboard up, the field being typed in and that field's submit button are still reachable
- **Nothing is covered** — a fixed bar · safe area · floating button does not cover content or actions (end padding = bar height + safe-area)
- **Nothing overflows** — long text · large type · a narrow screen wraps or shrinks the line. Nothing scrolls sideways or is clipped out of sight
- The way out is `back-header` · `close`, and waiting · empty · error is `states` — every screen needs them (the item files are the source of truth)
- If the design **explicitly** says otherwise, follow the input (principle 1). A design having drawn only one size is not explicit

## Items (18)

| id | Item | Recipe section | Keywords |
| --- | --- | --- | --- |
| `phone` | Phone number (country picker) | Phone number | phone, tel, telephone, mobile number, msisdn, 전화, 휴대폰, 핸드폰, 휴대전화 |
| `email` | Email | Email | email, e mail, 이메일 |
| `name` | Name | Name | =name, =full name, =first name, =last name, =given name, =family name, =이름, =성, 성명, 성함, 실명 |
| `birthdate` | Birthdate | Birthdate | birth, birthday, birthdate, dob, 생년월일, 생일, 출생 |
| `address` | Address | Address | address, 주소, 배송지, -email, -url, -ip, -mac, -web, -wallet, -이메일, -웹, -도메인, -지갑, -주소록 |
| `password` | Password | Password | password, passwd, pw, 비밀번호, 패스워드 |
| `code-input` | PIN · OTP grouped input | Code group | otp, pin, 2fa, verification code, security code, 인증번호, 인증 코드, 인증코드, 확인 코드, 핀번호, 핀 번호, -map |
| `login` | Social · email login | Login | - |
| `picker` | Country · list picker | Picker | country, 국가, 나라, dropdown, select, combobox, 드롭다운, 셀렉트, 콤보박스, 목록 선택, 선택 목록 |
| `back-header` | Back header | Back header | - |
| `close` | Modal · sheet close | Close | - |
| `tabbar` | Tab bar | Tab bar | - |
| `toast` | Notification message | Notification | - |
| `states` | Empty · loading · error states | States | - |
| `exit-confirm` | Exit confirmation | Exit confirmation | - |
| `permission` | Permission request | Permission | - |
| `camera` | Camera · photo picker | Camera | camera, selfie, photo upload, 카메라, 촬영, 셀카, 사진 선택, 사진 업로드 |
| `location` | Location | Location | gps, geolocation, current location, my location, 현재 위치, 내 위치 |

The `Keywords` cell is the **machine cue** that `prd-lint` (L7b) reads — if the `data` · `input form` cells and the F- id of a field-dictionary F- row contain one of these words but there is neither `Catalog: <id>` nor `No catalog: <reason>` (Korean `카탈로그 없음: <사유>`), it is a defect. Grammar: split by commas · English words match by whole word (case-insensitive) · Korean cues match as substrings (they are kept so that Korean documents are still caught) · `=word` only when the whole cell is that word · `-word` drops this item from the candidates when that word is present · `-` means no cue (an item that is not a field). To change a cue, fix only this cell (there is no copy in the script).
Global keyword exclusions: 토글, 스위치, 체크박스, 라디오, toggle, switch, checkbox, radio — if they are in the `input form` cell the field is not text entry, so there is no candidate.

An item file is `<id>.md` — each has (a) the spec (b) acceptance scenarios (`<id>.<n>` · what the user does → what the user sees) (c) when the input differs (d) what it does not do.
The scenario id becomes the test name in the recipe. When you add an item, add to the recipes too (web React · React Native packs' `resources/common-fields.md` · `common-ui.md`). Next.js reads `${CLAUDE_PLUGIN_ROOT}/guides/frontend/react-vite/resources/common-*.md` (input components as they are + `'use client'`, and only the back · exit components switch to `next/navigation`). The vue · vanilla packs and stacks without a pack implement directly from the item files alone (no recipe).
