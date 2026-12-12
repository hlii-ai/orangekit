<!-- orangekit-pack: app/react-native v3.35.0 -->
# Shared interface component recipes — back · close · tab bar · notification · states · confirmation · login · permission · camera · location

These are skeletons that carry the spec · scenarios of `guides/catalog/<id>.md` over to Expo Router + RN (input is in common-fields.md). These components are **C- rows** and screens use them.
Camera · location are **real device modules** — do not imitate them with a sample photo or fixed coordinates (permissions-and-devices.md owns `usePermission`).

## 1. Back header · exit confirmation (`back-header` · `exit-confirm`)

<!-- file: src/components/BackHeader.tsx -->
```tsx
// src/components/BackHeader.tsx — one `header` option on the Stack gives every stacked screen the same header. With no previous screen (a deep link), go to the parent
import { Pressable, Text, View } from 'react-native';
import { router } from 'expo-router';
export function goBackOrParent(parent: string) { if (router.canGoBack()) router.back(); else router.replace(parent as never); }

export function BackHeader(p: { title: string; parent: string; right?: React.ReactNode }) {
  return (
    <View style={{ flexDirection: 'row', alignItems: 'center', minHeight: 48 }}>
      <Pressable accessibilityRole="button" accessibilityLabel="Back" style={{ minWidth: 44, minHeight: 44 }} onPress={() => goBackOrParent(p.parent)}><Text>←</Text></Pressable>
      <Text accessibilityRole="header" numberOfLines={1} style={{ flex: 1 }}>{p.title}</Text>{p.right}
    </View>
  );
}
```

Hook it up in **one place, the layout**, like `app/(app)/_layout.tsx`'s `<Stack screenOptions={{ header: ({ options }) => <BackHeader title={options.title ?? ''} parent="/tasks" /> }} />` — screen files do not build a back button. The iOS edge swipe · Android system back are handled by the Stack with the same action (do not turn `gestureEnabled` off). A top-level tab (`(tabs)`) uses `headerShown: false` or a header without back.

<!-- file: src/lib/useLeaveGuard.ts -->
```ts
// src/lib/useLeaveGuard.ts — ask only when dirty. The back button · system back · edge swipe all arrive as beforeRemove
import { useEffect } from 'react';
import { Alert } from 'react-native';
import { useNavigation } from 'expo-router';
export function useLeaveGuard(dirty: boolean) {
  const nav = useNavigation();
  useEffect(() => nav.addListener('beforeRemove', (e) => {
    if (!dirty) return; e.preventDefault();
    Alert.alert('What you are writing will be lost', undefined, [
      { text: 'Keep editing', style: 'cancel' }, { text: 'Leave', style: 'destructive', onPress: () => nav.dispatch(e.data.action) }]);
  }), [dirty, nav]);
}
```

```tsx
// exit-confirm.1~2 — when not dirty, do not ask; when dirty, "Keep editing" / "Leave"
it('exit-confirm.2', async () => {
  const alert = jest.spyOn(Alert, 'alert'); const { navigation } = await renderWithGuard(<Form dirty />);
  navigation.goBack(); expect(alert).toHaveBeenCalledWith(expect.any(String), undefined, expect.arrayContaining([expect.objectContaining({ text: 'Leave' })]));
});
```

`renderWithGuard` is a project helper that puts `renderRouter` from `expo-router/testing-library` on top of `renderWithProviders`.

## 2. Modal · sheet close (`close`)

<!-- file: src/components/Sheet.tsx -->
```tsx
// src/components/Sheet.tsx — one modal · bottom-sheet component. ✕ · pressing outside · Android system back (onRequestClose) are the same onClose
import { Modal, Pressable, Text, View } from 'react-native';
export function Sheet(p: { open: boolean; title: string; onClose: () => void; children: React.ReactNode }) {
  return (
    <Modal visible={p.open} transparent animationType="slide" onRequestClose={p.onClose} accessibilityViewIsModal>
      <Pressable accessibilityLabel="Close backdrop" style={{ flex: 1, backgroundColor: 'rgba(0,0,0,.4)' }} onPress={p.onClose} />
      <View style={{ paddingBottom: 24 }}>
        <View style={{ flexDirection: 'row' }}><Text accessibilityRole="header" style={{ flex: 1 }}>{p.title}</Text>
          <Pressable accessibilityRole="button" accessibilityLabel="Close" style={{ minWidth: 44, minHeight: 44 }} onPress={p.onClose}><Text>✕</Text></Pressable></View>
        {p.children}
      </View>
    </Modal>
  );
}
```

For the safe area, add `useSafeAreaInsets().bottom` to `paddingBottom`. If drag-down is in the input, attach a `PanResponder` to the sheet body, but the closing path is the single `onClose` above.

```tsx
// close.1~2 — ✕ and system back are the same close
it('close.2', async () => {
  const onClose = jest.fn(); await render(<Sheet open title="Title" onClose={onClose}><Text>Content</Text></Sheet>);
  await fireEvent.press(screen.getByLabelText('Close')); await fireEvent(screen.getByText('Content').parent!.parent!.parent!, 'requestClose');
  expect(onClose).toHaveBeenCalledTimes(2);
});
```

## 3. Tab bar · notification · states (`tabbar` · `toast` · `states`)

The tab bar is decided in **one place**, `<Tabs screenOptions={{ headerShown: false, tabBarLabelStyle: … }}>` in `app/(app)/(tabs)/_layout.tsx` (labels are always visible, the current tab is distinguished by color + weight, and Tabs supplies the bottom inset). Pressing an already selected tab again goes to that tab's first screen — that is Expo Router's default behavior, so do not turn it off.

<!-- file: src/lib/notify.ts -->
```ts
// src/lib/notify.ts — one notification channel. Success lasts 4 seconds, an error until dismissed. The same text is merged. ToastHost goes once in the root layout
import { create } from 'zustand';
export type Notice = { id: string; kind: 'success' | 'error'; msg: string; retry?: () => void };
export const useNotices = create<{ list: Notice[]; push: (n: Notice) => void; dismiss: (id: string) => void }>((set, get) => ({
  list: [],
  push: (n) => { if (get().list.some((x) => x.id === n.id)) return; set({ list: [...get().list, n].slice(-3) });
    if (n.kind === 'success') setTimeout(() => get().dismiss(n.id), 4000); },
  dismiss: (id) => set({ list: get().list.filter((x) => x.id !== id) }),
}));
export const notify = {
  success: (msg: string) => useNotices.getState().push({ id: msg, kind: 'success', msg }),
  error: (msg: string, retry?: () => void) => useNotices.getState().push({ id: msg, kind: 'error', msg, retry }),
};
```

`ToastHost` reads `useNotices` and draws with `accessibilityRole="alert"` (errors) / `accessibilityLiveRegion="polite"` (success), and has dismiss · retry buttons. Its position avoids the top/bottom insets of `useSafeAreaInsets()` + the tab bar height.
The state components are the `LoadingView` · `EmptyView` · `ErrorView` of screens-and-states.md, and `states.1~5` is proven by that screen's tests (for offline, when `onlineManager.isOnline()` is false the connectivity message comes first).

```ts
// toast.2~3 — an error stays and the same text does not stack
it('toast.3', () => { notify.error('Failed'); notify.error('Failed'); expect(useNotices.getState().list).toHaveLength(1); });
it('toast.1 success vanishes automatically', () => { jest.useFakeTimers(); notify.success('Saved'); jest.advanceTimersByTime(4001); expect(useNotices.getState().list).toHaveLength(0); });
```

## 4. Login (`login`)

The screen takes only the providers the input named, as a `providers` array, and draws them (the array is the definition). Email login is `EmailField` + `PasswordField(mode="current")`, and social is opened by `useAuth` of the auth variant (`auth-and-session.md`) — the login screen does not implement OAuth itself. Submit locks the button while `isPending` (`login.5`: pressing twice still makes one request), the failure wording is one only, and a cancel from closing the provider window quietly stays on the login screen. Navigation after login goes through `safeInternalHref`.

## 5. Permission · camera · location (`permission` · `camera` · `location`)

The permission screen · guidance branches directly on the state of `usePermission(kind)` (`undetermined | granted | denied | blocked`): the request happens **at the moment the button is pressed** (no batch request at app start), `blocked` is an `openSettings()` path + the alternative, and when the user comes back from settings the hook re-reads. No device is judged separately with `Camera.isAvailableAsync()` · `Location.hasServicesEnabledAsync()` to distinguish it from permission guidance.

<!-- file: src/components/CameraCapture.tsx -->
```tsx
// src/components/CameraCapture.tsx — a real CameraView. On denied · permanently denied · no device, a status message + a photo-picking alternative (no sample photo)
import { useRef } from 'react';
import { Pressable, Text, View } from 'react-native';
import { CameraView } from 'expo-camera';
import { usePermission } from '@/device/permissions';

export function CameraCapture(p: { onCapture: (uri: string) => void; onPickFromLibrary: () => void; available: boolean }) {
  const cam = useRef<CameraView>(null); const perm = usePermission('camera');
  if (!p.available) return <Fallback text="This device has no camera" onPick={p.onPickFromLibrary} />;
  if (perm.state === 'blocked') return <Fallback text="Turn the camera on in Settings" onPick={p.onPickFromLibrary} action={{ label: 'Open Settings', run: perm.openSettings }} />;
  if (perm.state === 'denied') return <Fallback text="Camera permission is required" onPick={p.onPickFromLibrary} action={{ label: 'Ask again', run: async () => { await perm.request(); } }} />;
  if (perm.state !== 'granted') return <Fallback text="Take a photo with the camera" onPick={p.onPickFromLibrary} action={{ label: 'Turn on camera', run: async () => { await perm.request(); } }} />;
  return (
    <View style={{ flex: 1 }}>
      <CameraView ref={cam} style={{ flex: 1 }} facing="back" />
      <Pressable accessibilityRole="button" accessibilityLabel="Take photo" style={{ minHeight: 64 }}
        onPress={async () => { const shot = await cam.current?.takePictureAsync(); if (shot?.uri) p.onCapture(shot.uri); }}><Text>●</Text></Pressable>
    </View>
  );
}
function Fallback(p: { text: string; onPick: () => void; action?: { label: string; run: () => void } }) {
  return (<View><Text accessibilityRole="alert">{p.text}</Text>
    {p.action ? <Pressable accessibilityRole="button" onPress={p.action.run}><Text>{p.action.label}</Text></Pressable> : null}
    <Pressable accessibilityRole="button" onPress={p.onPick}><Text>Choose photo</Text></Pressable></View>);
}
```

Location uses the same frame: call `Location.getCurrentPositionAsync({ accuracy: Balanced })` only when `permission.state === 'granted'` (the time limit via `Promise.race`), and report a failure distinguishing denied · off · timeout together with the **manual-entry path**. Tracking (`watchPositionAsync`) calls `remove()` when leaving the screen.

```tsx
// camera.4 permanent denial → settings path + alternative, no sample photo · permission.4
jest.mock('@/device/permissions');
it('camera.4 · permission.4', async () => {
  jest.mocked(usePermission).mockReturnValue({ state: 'blocked', request: jest.fn(), openSettings: jest.fn() });
  await render(<CameraCapture available onCapture={() => {}} onPickFromLibrary={() => {}} />);
  expect(screen.getByText('Turn the camera on in Settings')).toBeTruthy(); expect(screen.getByText('Open Settings')).toBeTruthy(); expect(screen.getByText('Choose photo')).toBeTruthy();
  expect(screen.queryByLabelText('Take photo')).toBeNull();
});
```

jest has no real camera · location — prove the state branching as a unit like the above, and confirm that the stream really comes up on a simulator · device (`unverified: simulator/real device required`).

## Misuse list ① — web habit → the current RN form

| Old habit | Current form |
| --- | --- |
| `<Pressable onPress={() => router.back()}>` in every screen | One `BackHeader` in the layout. A deep link uses `goBackOrParent` |
| `<dialog>` · outside click | `Modal` + `onRequestClose` (Android back) + an outside `Pressable` |
| A sample `Image` on the capture screen and a shutter | `CameraView`. Denied · none are status messages |

## Misuse list ② — confusable pairs

| What is often chosen wrongly | Exact conditions for applying it |
| --- | --- |
| `router.back()` vs `router.replace(parent)` | `back()` only when `canGoBack()` is true. A deep-link · notification entry does `replace` to the parent |
| `beforeRemove` vs `onRequestClose` | Leaving a screen is `beforeRemove`, closing a modal is `onRequestClose` — mix them and the system back leaves the screen instead of the modal |
