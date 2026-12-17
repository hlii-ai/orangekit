<!-- orangekit-pack: app/react-native v3.35.0 -->
# Shared input component recipes — one React Native component per catalog item

These are the component · test skeletons that carry `guides/catalog/<id>.md` (the stack-agnostic spec and acceptance scenarios) over to RN. The spec is owned by the catalog, and if the input (planning document · design) differs, the input wins.
Build each once in W0 and every screen uses it. Test names start with the scenario id (`phone.3 ...` — conformance counts by name). The test tools are `renderWithProviders` from config-and-testing.md and RNTL 14 (`render` · `fireEvent` · `userEvent` are **Promises**, so `await` them).
RN has no iOS input zoom — the 16px text rule applies only to inputs inside a web view (webview.md). Instead, give `keyboardType` · `autoComplete` · `textContentType` according to the field's meaning.

## 1. Common frame — label · error · accessibility wiring

<!-- file: src/components/fields/FieldShell.tsx -->
```tsx
// src/components/fields/FieldShell.tsx — ties the label · error text to the input. The error is read as an alert
import { Text, View } from 'react-native';
export function FieldShell(p: { label: string; error?: string; children: React.ReactNode }) {
  return (
    <View>
      <Text accessibilityRole="text">{p.label}</Text>
      {p.children}
      {p.error ? <Text accessibilityRole="alert" accessibilityLiveRegion="polite">{p.error}</Text> : null}
    </View>
  );
}
```

On the input side, give `accessibilityLabel={label}` (RN has no `htmlFor`). Turn the error on only after blur (`touched` via `onBlur`).

## 2. Phone number · email · name (`phone` · `email` · `name`)

<!-- file: src/components/fields/PhoneField.tsx -->
```tsx
// src/components/fields/PhoneField.tsx — country picker (default + change, search if many) + digits only + per-country digit count. The value is E.164
import { useState } from 'react';
import { Pressable, Text, TextInput, View } from 'react-native';
import { FieldShell } from './FieldShell';

export type Country = { code: string; name: string; dial: string; min: number; max: number };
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

export function PhoneField(p: { countries: Country[]; defaultCode: string; label: string; onChange: (e164: string) => void; pick: (cs: Country[], cur: string) => Promise<string | null> }) {
  const [code, setCode] = useState(p.defaultCode); const [num, setNum] = useState(''); const [touched, setTouched] = useState(false);
  const c = p.countries.find((x) => x.code === code)!;
  const err = touched && (num.length < c.min || num.length > c.max) ? `Enter a ${c.min}-${c.max} digit number` : undefined;
  const emit = (cc: Country, n: string) => p.onChange(n ? `+${cc.dial}${n}` : '');
  return (
    <FieldShell label={p.label} error={err}>
      <View style={{ flexDirection: 'row' }}>
        <Pressable accessibilityRole="button" accessibilityLabel="Country" style={{ minHeight: 44 }}
          onPress={async () => { const next = await p.pick(p.countries, code); if (next) { setCode(next); emit(p.countries.find((x) => x.code === next)!, num); } }}>
          <Text>{c.name} +{c.dial} ▾</Text>
        </Pressable>
        <TextInput accessibilityLabel={p.label} style={{ flex: 1 }} keyboardType="phone-pad" autoComplete="tel-national" textContentType="telephoneNumber"
          value={num} onBlur={() => setTouched(true)} onChangeText={(t) => { const n = cleanNational(t, c, isBulk(num, t)); setNum(n); emit(c, n); }} />
      </View>
    </FieldShell>
  );
}
```

`pick` is the function that opens the country picker sheet (`picker`, §3) — do not rebuild the picker UI inside this component. If there is only one country, the array has one entry and the ▾ look is not drawn.

```tsx
// src/components/fields/PhoneField.test.tsx — phone.1 · phone.3 · phone.5
const KR = { code: 'KR', name: 'Korea', dial: '82', min: 9, max: 10 }, ID = { code: 'ID', name: 'Indonesia', dial: '62', min: 9, max: 12 };
const IN = { code: 'IN', name: 'India', dial: '91', min: 10, max: 10 };
it('phone.1 a number that starts with the same digits as the country code stays as typed', async () => {
  const onChange = jest.fn(); await render(<PhoneField countries={[IN]} defaultCode="IN" label="Phone" onChange={onChange} pick={async () => null} />);
  const input = screen.getByLabelText('Phone'); for (let i = 1; i <= 10; i++) await fireEvent.changeText(input, '9123456789'.slice(0, i));  // type one character at a time
  expect(input.props.value).toBe('9123456789'); expect(onChange).toHaveBeenLastCalledWith('+919123456789');
});
it('phone.3 a pasted +country code · spaces · hyphens are cleaned up', async () => {
  await render(<PhoneField countries={[IN]} defaultCode="IN" label="Phone" onChange={() => {}} pick={async () => null} />);
  const input = screen.getByLabelText('Phone'); await fireEvent.changeText(input, '+91 91234-56789'); expect(input.props.value).toBe('9123456789');
});
it('phone.3 letters are cleaned up and a short number shows its reason', async () => {
  await render(<PhoneField countries={[KR, ID]} defaultCode="KR" label="Phone" onChange={() => {}} pick={async () => null} />);
  const input = screen.getByLabelText('Phone'); await fireEvent.changeText(input, 'ab12-3'); expect(input.props.value).toBe('123');
  await fireEvent(input, 'blur'); expect(screen.getByRole('alert')).toHaveTextContent('9-10 digit');
});
it('phone.5 changing the country keeps the number', async () => {
  const onChange = jest.fn(); await render(<PhoneField countries={[KR, ID]} defaultCode="KR" label="Phone" onChange={onChange} pick={async () => 'ID'} />);
  await fireEvent.changeText(screen.getByLabelText('Phone'), '1012345678'); await fireEvent.press(screen.getByLabelText('Country'));
  await waitFor(() => expect(onChange).toHaveBeenLastCalledWith('+621012345678'));
});
```

Email: `keyboardType="email-address" autoCapitalize="none" autoCorrect={false} autoComplete="email" textContentType="emailAddress"`, strip whitespace in `onChangeText`, store lowercase.
Name: `autoComplete="name" textContentType="name"`, block only `/[\p{N}\p{Extended_Pictographic}]/u` and do not narrow the character classes.

## 3. Birthdate · address · picker (`birthdate` · `address` · `picker`)

Birthdate defaults to three numeric fields (`keyboardType="number-pad"`, `maxLength` 4·2·2, `ref.focus()` to the next field when full); if the input drew a calendar, draw day · month · year lists + a Done button in a sheet and set the value only on Done (month names in the display language). The system date dialog (`@react-native-community/datetimepicker`) is drawn in the device language, so use it only when the display language follows the device language — it is not in this pack's pkgs; to use it, add it with `expo install` and put it in pkgs · version pinning (on iOS, the spinner with `locale` set + a Done button). The verdict function is the same as on the web.

```ts
// src/lib/dateValid.ts — birthdate.2 a date that does not exist · the future
export const isRealPastDate = (y: number, m: number, d: number, today = new Date()) => {
  const t = new Date(y, m - 1, d);
  return t.getFullYear() === y && t.getMonth() === m - 1 && t.getDate() === d && t <= today && y >= 1900;
};
it('birthdate.2', () => { expect(isRealPastDate(2024, 2, 30)).toBe(false); expect(isRealPastDate(1990, 2, 28)).toBe(true); });
```

Address: each field gets `autoComplete="address-line1" ...` (`postal-code` uses `keyboardType="number-pad"`). If a search service is in the input, **an "Enter manually" button is always below the result list** — it shows with the reason on a failure · no results (`address.2`). Submit errors are gathered per field at once, and the values of the correct fields stay.

Picker: 12 or fewer use an `ActionSheet`/`Modal` list; more use a search input + `FlatList`. The picker sheet also uses the single `Sheet` component of §common-ui. Closing leaves the value as it is.

## 4. Password · code group (`password` · `code-input`)

<!-- file: src/components/fields/CodeInput.tsx -->
```tsx
// src/components/fields/CodeInput.tsx — the cell count is a prop. One hidden input takes the value and the cells are drawings → paste · autofill (one-time-code) work as they are
import { useRef } from 'react';
import { Pressable, Text, TextInput, View } from 'react-native';
export function CodeInput(p: { length: number; value: string; onChange: (v: string) => void; masked?: boolean; label: string }) {
  const input = useRef<TextInput>(null);
  const set = (v: string) => p.onChange(v.replace(/\D/g, '').slice(0, p.length));
  // pressing a filled group clears it all and takes it from the start again
  const press = () => { if (p.value.length === p.length) p.onChange(''); input.current?.focus(); };
  return (
    <View accessibilityRole="none" accessibilityLabel={`${p.label}, ${p.length} digits`}>
      <Pressable onPress={press} accessibilityLabel={`${p.label} entry`} style={{ flexDirection: 'row' }}>
        {Array.from({ length: p.length }, (_, i) => <Text key={i} style={{ width: 40, textAlign: 'center' }}>{p.value[i] ? (p.masked ? '●' : p.value[i]) : '·'}</Text>)}
      </Pressable>
      <TextInput ref={input} accessibilityLabel={`${p.label} hidden input`} value={p.value} onChangeText={set} keyboardType="number-pad" maxLength={p.length}
        autoComplete="sms-otp" textContentType="oneTimeCode" style={{ position: 'absolute', opacity: 0, height: 1, width: 1 }} />
    </View>
  );
}
```

```tsx
// code-input.4 pressing a filled group clears it · code-input.5 letters do not go in
function Harness() { const [v, setV] = useState(''); return <CodeInput length={4} label="Verification" value={v} onChange={setV} />; }
it('code-input.4', async () => {
  await render(<Harness />); await fireEvent.changeText(screen.getByLabelText('Verification hidden input'), '12a34');
  expect(screen.getByLabelText('Verification hidden input').props.value).toBe('1234');
  await fireEvent.press(screen.getByLabelText('Verification entry')); expect(screen.getByLabelText('Verification hidden input').props.value).toBe('');
});
```

Password: `secureTextEntry` + a show toggle (`accessibilityState={{ checked }}`) + `autoComplete={mode === 'new' ? 'new-password' : 'current-password'}` + a rules checklist (shown before typing), pasting allowed.

## Misuse list ① — web habit → the current RN form

| Old habit | Current form |
| --- | --- |
| `<input type="tel">` · `inputMode` | `TextInput keyboardType="phone-pad"` + `autoComplete="tel-national"` |
| `autoComplete="one-time-code"` | RN uses both `autoComplete="sms-otp"` (Android) + `textContentType="oneTimeCode"` (iOS) |
| Six `TextInput`s, one per cell, for the code | One hidden input + drawn cells — paste · autofill go in at once |

## Misuse list ② — confusable pairs

| What is often chosen wrongly | Exact conditions for applying it |
| --- | --- |
| `keyboardType="numeric"` vs `"number-pad"` | Phone · code use `phone-pad`/`number-pad`. `numeric` adds a decimal key on iOS |
| Blocking with `onChangeText` vs `maxLength` | `maxLength` blocks length (even during IME composition), and `onChangeText` cleans up the character class |
