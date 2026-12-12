# Fixture PRD (for the usage test's self-check — a neutral example)

## 3. Functional requirements

### 3.1 Screen behavior

| ID | Screen | Element | Kind | State | What is seen · what happens | Source |
| --- | --- | --- | --- | --- | --- | --- |
| FR-001 | Input | Code field | control | - | a wrong code shows a reason text, a right one goes to detail | fixture |
| FR-001.nav | Input | Exit path | control | tab root | none | Assumption: quality baseline (navigation) |
| FR-002 | Name | Name field | control | - | type and go next | fixture |
| FR-003 | Done | Done text | live area | - | text saying it is finished | fixture |
| FR-004.admin | Admin | Admin list | control | - | the operator adds it | fixture |

### 3.4 Behavior table

Display language: English

| ID | Data | Input | Blocked at input | Shown immediately | Correction | Disabled reason | Rules | Screens |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| F-code | Code | keypad | digits only, 4 characters | text below | erase and retype | - | R-01 | Input |
| F-name | Name | one line | length | text below | erase and retype | - | - | Name |
| F-label | Done text | - (display only) | - | - | - | - | - | Done |

| ID | Rule | Enforced at | User message | Server response | Basis |
| --- | --- | --- | --- | --- | --- |
| R-01 | The code is 4 digits | input, server | That code is not right | 422 | fixture |
