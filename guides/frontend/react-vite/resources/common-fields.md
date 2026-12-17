<!-- orangekit-pack: frontend/react-vite v3.36.0 -->
# Shared input component recipes — one component per catalog item

These are the **component skeletons and test skeletons** that carry `guides/catalog/<id>.md` (the stack-agnostic spec and acceptance scenarios) over to React.
The spec is owned by the catalog — only code lives here. If the input (planning document · design) differs from the catalog, the input wins and only the values of these skeletons change.
Build each component once in W0 (the design-system slice) and every screen uses it. Test names start with the scenario id (`phone.3 ...` — conformance counts by name).
Next.js uses these skeletons as they are, adding `'use client'` at the top of the interactive component files.

## 1. Common frame — `Field` owns the label · error · wiring

`Field` (component-patterns.md §7) already provides the label · `aria-describedby` · `role="alert"`. Every component below goes inside it,
and the input text is **16px or larger** (`text-base`) — smaller and iOS zooms in on focus.

<!-- file: src/components/fields/useBlurError.ts -->
```ts
// src/components/fields/useBlurError.ts — turns the error on only at blur (do not notify while typing)
import { useState } from 'react';
export function useBlurError(check: (v: string) => string | undefined) {
  const [touched, setTouched] = useState(false);
  return { onBlur: () => setTouched(true), show: (v: string) => (touched ? check(v) : undefined) };
}
```

## 2. Phone number · email · name (`phone` · `email` · `name`)

<!-- file: src/components/fields/PhoneField.tsx -->
```tsx
// src/components/fields/PhoneField.tsx — country picker (default + change) + digits only + per-country digit count. The value is E.164
import { useId, useState } from 'react';
import { Field } from '@/components/common/Field';
import { useBlurError } from './useBlurError';

export type Country = { code: string; name: string; dial: string; min: number; max: number };
export const toE164 = (c: Country, national: string) => `+${c.dial}${national}`;
// Cleanup: digits only · strip a leading 0 (domestic prefix). **Strip the country code only for a paste · autofill (several characters changed at once) or when it starts with `+`** —
// stripping it in character-by-character typing breaks a number that starts with the same digits as the country code (9123456789 under +91)
export const isBulk = (prev: string, next: string, inputType?: string) =>
  /^insertFrom(Paste|Drop)/.test(inputType ?? '') || Math.abs(next.length - prev.length) > 1;
export const cleanNational = (raw: string, c: Country, bulk = false) => {
  let d = raw.replace(/\D/g, '');
  const intl = raw.trim().startsWith('+') || (bulk && d.length > c.max);
  if (intl) { d = d.replace(/^00/, ''); if (d.startsWith(c.dial)) d = d.slice(c.dial.length); }
  return d.replace(/^0+/, '').slice(0, c.max);
};

export function PhoneField(p: { countries: Country[]; defaultCode: string; label: string; onChange: (e164: string) => void }) {
  const id = useId();
  const [code, setCode] = useState(p.defaultCode);
  const [num, setNum] = useState('');
  const c = p.countries.find((x) => x.code === code)!;
  const err = useBlurError((v) => (v.length < c.min || v.length > c.max ? `Enter a ${c.min}-${c.max} digit number` : undefined));
  const update = (cc: Country, n: string) => p.onChange(n ? toE164(cc, n) : '');
  return (
    <Field label={p.label} htmlFor={id} error={err.show(num)}>
      <div className="flex gap-2">
        <select aria-label="Country" className="text-base" value={code}
          onChange={(e) => { setCode(e.target.value); update(p.countries.find((x) => x.code === e.target.value)!, num); }}>
          {p.countries.map((x) => <option key={x.code} value={x.code}>{x.name} +{x.dial}</option>)}
        </select>
        <input id={id} className="text-base flex-1" type="tel" inputMode="tel" autoComplete="tel-national" value={num}
          onBlur={err.onBlur}
          onChange={(e) => { const v = e.target.value; const n = cleanNational(v, c, isBulk(num, v, (e.nativeEvent as InputEvent).inputType)); setNum(n); update(c, n); }} />
      </div>
    </Field>
  );
}
```

<!-- file: src/components/fields/PhoneField.test.tsx -->
```tsx
// src/components/fields/PhoneField.test.tsx — phone.1 · phone.3 · phone.5
import { expect, it, vi } from 'vitest';
import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { PhoneField } from './PhoneField';
const KR = { code: 'KR', name: 'Korea', dial: '82', min: 9, max: 10 }, ID = { code: 'ID', name: 'Indonesia', dial: '62', min: 9, max: 12 };
const IN = { code: 'IN', name: 'India', dial: '91', min: 10, max: 10 };
it('phone.1 a number that starts with the same digits as the country code stays as typed', async () => {
  const user = userEvent.setup(); const onChange = vi.fn(); render(<PhoneField countries={[IN]} defaultCode="IN" label="Phone" onChange={onChange} />);
  const input = screen.getByLabelText('Phone'); await user.type(input, '9123456789');
  expect(input).toHaveValue('9123456789'); expect(onChange).toHaveBeenLastCalledWith('+919123456789');
});
it('phone.3 a pasted +country code · spaces · hyphens are cleaned up', async () => {
  const user = userEvent.setup(); render(<PhoneField countries={[IN]} defaultCode="IN" label="Phone" onChange={() => {}} />);
  const input = screen.getByLabelText('Phone'); await user.click(input); await user.paste('+91 91234-56789'); expect(input).toHaveValue('9123456789');
});
it('phone.3 letters are cleaned up and a short number shows its reason under the field', async () => {
  const user = userEvent.setup(); render(<PhoneField countries={[KR, ID]} defaultCode="KR" label="Phone" onChange={() => {}} />);
  const input = screen.getByLabelText('Phone'); await user.type(input, 'ab12-3'); expect(input).toHaveValue('123');
  await user.tab(); expect(await screen.findByRole('alert')).toHaveTextContent('9-10 digit');
});
it('phone.5 changing the country keeps the number and changes the rules', async () => {
  const user = userEvent.setup(); const onChange = vi.fn();
  render(<PhoneField countries={[KR, ID]} defaultCode="KR" label="Phone" onChange={onChange} />);
  await user.type(screen.getByLabelText('Phone'), '1012345678'); await user.selectOptions(screen.getByLabelText('Country'), 'ID');
  expect(screen.getByLabelText('Phone')).toHaveValue('1012345678'); expect(onChange).toHaveBeenLastCalledWith('+621012345678');
});
```

`email` · `name` use the same frame. Email: `type="email" inputMode="email" autoComplete="email" autoCapitalize="none" autoCorrect="off"`,
`.replace(/\s/g, '')` in `onChange`, compare · store with `.toLowerCase()`, and the format `/^[^@\s]+@[^@\s]+\.[^@\s]+$/` at blur. Name: `autoComplete="name"`,
block only `/[\p{N}\p{Extended_Pictographic}]/u` (do not narrow the character classes), `trim()` · collapse repeated spaces into one · a `maxLength` cap.

<!-- file: src/components/fields/EmailField.tsx -->
```tsx
// src/components/fields/EmailField.tsx — strip whitespace · store lowercase · format error only after blur
import { useId, useState } from 'react';
import { Field } from '@/components/common/Field';
import { useBlurError } from './useBlurError';

export const EMAIL_RE = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;
export function EmailField(p: { label: string; onChange: (email: string) => void }) {
  const id = useId();
  const [v, setV] = useState('');
  const err = useBlurError((x) => (x && !EMAIL_RE.test(x) ? 'That email format is not valid' : undefined));
  return (
    <Field label={p.label} htmlFor={id} error={err.show(v)}>
      <input id={id} className="text-base" type="email" inputMode="email" autoComplete="email" autoCapitalize="none" autoCorrect="off"
        value={v} onBlur={err.onBlur} onChange={(e) => { const n = e.target.value.replace(/\s/g, ''); setV(n); p.onChange(n.toLowerCase()); }} />
    </Field>
  );
}
```

<!-- file: src/components/fields/EmailField.test.tsx -->
```tsx
// src/components/fields/EmailField.test.tsx — email.2 · email.3
import { expect, it, vi } from 'vitest';
import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { EmailField } from './EmailField';

it('email.2 a value without @ is an error after blur', async () => {
  const user = userEvent.setup(); render(<EmailField label="Email" onChange={() => {}} />);
  await user.type(screen.getByLabelText('Email'), 'abc'); expect(screen.queryByRole('alert')).toBeNull();
  await user.tab(); expect(await screen.findByRole('alert')).toBeInTheDocument();
});
it('email.3 pasted whitespace is cleaned up and the value goes out lowercase', async () => {
  const user = userEvent.setup(); const onChange = vi.fn(); render(<EmailField label="Email" onChange={onChange} />);
  const input = screen.getByLabelText('Email'); await user.click(input); await user.paste(' A@B.Co ');
  expect(input).toHaveValue('A@B.Co'); expect(onChange).toHaveBeenLastCalledWith('a@b.co');
});
```

## 3. Birthdate · address · picker (`birthdate` · `address` · `picker`)

Birthdate: **three numeric fields** for year · month · day (`inputMode="numeric"`, `maxLength` 4·2·2), and when the digit count fills, `ref.focus()` moves to the next field.
Validation is whether `new Date(y, m-1, d)` comes back with the same y·m·d + no future. The value is `YYYY-MM-DD`. If the input drew a calendar, use day · month · year `<select>`s + a confirm button (month names from `Intl.DateTimeFormat(display language, { month: 'long' })`) and set the value only on confirm — `<input type="date">` is drawn in the browser language and fires change when only the year or month changes, so do not use it. Do not build a month calendar grid.

<!-- file: src/components/fields/dateValid.ts -->
```ts
// src/components/fields/dateValid.ts — birthdate.2 a date that does not exist · the future
export const isRealPastDate = (y: number, m: number, d: number, today = new Date()) => {
  const t = new Date(y, m - 1, d);
  return t.getFullYear() === y && t.getMonth() === m - 1 && t.getDate() === d && t <= today && y >= 1900;
};
```

<!-- file: src/components/fields/dateValid.test.ts -->
```ts
// src/components/fields/dateValid.test.ts
import { expect, it } from 'vitest';
import { isRealPastDate } from './dateValid';

it('birthdate.2 a date that does not exist · the future is rejected and a real past date is accepted', () => {
  expect(isRealPastDate(2024, 2, 30)).toBe(false); expect(isRealPastDate(2999, 1, 1)).toBe(false); expect(isRealPastDate(1990, 2, 28)).toBe(true);
});
```

Address: a field object `{ line1, line2, city, region, postal }`, each with `autoComplete="address-line1" ...`. Search (when the input has it) is a result list + **a "Enter manually" button is always there** —
on a failure · no results, that button shows with the reason and pressing it opens the fields (`address.2`). At submit, gather the errors of all fields at once and keep the values of the correct fields.

Picker: 12 or fewer use `<select>`; more use a search input + `role="listbox"`/`role="option"` + close with Esc + focus returns to the trigger after closing.

<!-- file: src/components/fields/filterOptions.ts -->
```ts
// src/components/fields/filterOptions.ts — picker.3 search filters (by both name and phone country code) and the caller shows the no-match notice
export const filterOptions = <T extends { name: string; dial?: string }>(all: T[], q: string) =>
  all.filter((o) => (o.name + (o.dial ?? '')).toLowerCase().includes(q.trim().toLowerCase()));
```

<!-- file: src/components/fields/filterOptions.test.ts -->
```ts
// src/components/fields/filterOptions.test.ts
import { expect, it } from 'vitest';
import { filterOptions } from './filterOptions';

it('picker.3 search filters and an empty list means no match', () => {
  expect(filterOptions([{ name: 'Korea', dial: '82' }], '82')).toHaveLength(1); expect(filterOptions([{ name: 'Korea' }], 'zz')).toHaveLength(0);
});
```

## 4. Password · code group (`password` · `code-input`)

<!-- file: src/components/fields/PasswordField.tsx -->
```tsx
// src/components/fields/PasswordField.tsx — hidden + show toggle + rules checklist (shown before typing)
import { useId, useState } from 'react';
import { Field } from '@/components/common/Field';

export type PwRule = { id: string; text: string; ok: (v: string) => boolean };
export function PasswordField(p: { label: string; rules: PwRule[]; mode: 'new' | 'current'; value: string; onChange: (v: string) => void }) {
  const id = useId(); const [shown, setShown] = useState(false);
  return (
    <Field label={p.label} htmlFor={id}>
      <div className="flex">
        <input id={id} className="text-base flex-1" type={shown ? 'text' : 'password'} value={p.value}
          autoComplete={p.mode === 'new' ? 'new-password' : 'current-password'} autoCapitalize="none" autoCorrect="off"
          onChange={(e) => p.onChange(e.target.value)} />
        <button type="button" aria-pressed={shown} onClick={() => setShown((s) => !s)}>{shown ? 'Hide' : 'Show'}</button>
      </div>
      <ul>{p.rules.map((r) => <li key={r.id} data-ok={r.ok(p.value)}>{r.ok(p.value) ? '✓' : '·'} {r.text}</li>)}</ul>
    </Field>
  );
}
```

<!-- file: src/components/fields/PasswordField.test.tsx -->
```tsx
// src/components/fields/PasswordField.test.tsx — password.2 show toggle
import { expect, it } from 'vitest';
import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { PasswordField } from './PasswordField';

it('password.2 the show toggle switches between hidden and visible', async () => {
  const user = userEvent.setup(); render(<PasswordField label="Password" mode="new" rules={[]} value="abc" onChange={() => {}} />);
  const input = screen.getByLabelText('Password'); expect(input).toHaveAttribute('type', 'password');
  await user.click(screen.getByRole('button', { name: 'Show' })); expect(input).toHaveAttribute('type', 'text');
});
```

<!-- file: src/components/fields/CodeInput.tsx -->
```tsx
// src/components/fields/CodeInput.tsx — the cell count is a prop. Paste distribution · erasing goes to the previous cell · pressing a filled group clears it all
import { useRef } from 'react';
export function CodeInput(p: { length: number; value: string; onChange: (v: string) => void; masked?: boolean; label: string }) {
  const refs = useRef<(HTMLInputElement | null)[]>([]);
  const digits = p.value.padEnd(p.length).split('');
  const focus = (i: number) => refs.current[Math.max(0, Math.min(p.length - 1, i))]?.focus();
  const set = (v: string) => p.onChange(v.replace(/\D/g, '').slice(0, p.length));
  return (
    <div role="group" aria-label={`${p.label}, ${p.length} digits`} onClick={() => { if (p.value.length === p.length) { p.onChange(''); focus(0); } }}>
      {digits.map((d, i) => (
        <input key={i} ref={(el) => { refs.current[i] = el; }} className="text-base w-10 text-center" aria-label={`Digit ${i + 1}`}
          inputMode="numeric" autoComplete={i === 0 ? 'one-time-code' : 'off'} type={p.masked ? 'password' : 'text'} value={d.trim()}
          onPaste={(e) => { e.preventDefault(); set(e.clipboardData.getData('text')); focus(p.length - 1); }}
          onChange={(e) => { const c = e.target.value.replace(/\D/g, '').slice(-1); if (!c) return; set(p.value.slice(0, i) + c); focus(i + 1); }}
          onKeyDown={(e) => { if (e.key === 'Backspace') { e.preventDefault(); set(p.value.slice(0, d.trim() ? i : Math.max(0, i - 1))); focus(d.trim() ? i : i - 1); } }} />
      ))}
    </div>
  );
}
```

<!-- file: src/components/fields/CodeInput.test.tsx -->
```tsx
// src/components/fields/CodeInput.test.tsx — code-input.2 paste · code-input.4 pressing a filled group clears it all
import { useState } from 'react';
import { expect, it } from 'vitest';
import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { CodeInput } from './CodeInput';

function Harness() { const [v, setV] = useState(''); return <CodeInput length={4} label="Verification code" value={v} onChange={setV} />; }
it('code-input.2 a paste is split across the cell count', async () => {
  const user = userEvent.setup(); render(<Harness />);
  await user.click(screen.getByLabelText('Digit 1')); await user.paste('12-34 56');
  expect(screen.getAllByRole('textbox').map((el) => (el as HTMLInputElement).value).join('')).toBe('1234');
});
it('code-input.4 pressing any cell of a filled group clears the whole group', async () => {
  const user = userEvent.setup(); render(<Harness />);
  await user.click(screen.getByLabelText('Digit 1')); await user.paste('1234');
  await user.click(screen.getByLabelText('Digit 3'));
  screen.getAllByRole('textbox').forEach((el) => expect(el).toHaveValue(''));
  expect(screen.getByLabelText('Digit 1')).toHaveFocus();
});
```

## Misuse list ① — the habit of rebuilding per screen → one component

| Habit | Current form |
| --- | --- |
| Use `<input type="tel">` directly in a screen and fix the country as a `+62` string | Inject a country array into `PhoneField`. If the input names only one country, the array has one entry |
| Validate only with `zod` at submit and block nothing in the field | Block in `onChange` and notify at blur. Server validation goes in the "server" slot of R- |
| Build a PIN as a single-field `maxLength` input so fixing a typo means erasing everything | `CodeInput`: pressing a cell clears it and starts over |

## Misuse list ② — confusable pairs

| What is often chosen wrongly | Exact conditions for applying it |
| --- | --- |
| `type="number"` vs `inputMode="numeric"` | Phone · code · postal code are numeric **strings** — `type="text"` + `inputMode`. `number` erases leading zeros and the wheel changes the value |
| `autoComplete="off"` vs the correct token | Do not turn it off. Give the token that fits the field's meaning (`tel-national` · `one-time-code` · `new-password`) |
