<!-- orangekit-pack: frontend/react-vite v3.36.0 -->
# Shared interface component recipes — back · close · tab bar · notification · states · confirmation · login · permission · device

These are skeletons that carry the spec · scenarios of `guides/catalog/<id>.md` over to React (input components are in common-fields.md). These components are **C- rows** (tasks.md "Shared components"), and
screens only use them — building a back button · close · tab bar · notification directly in a screen is counted as a defect by `conformance.sh fields`. Next.js adds `'use client'` at the top of the file and switches only `BackHeader` · `useLeaveGuard` to `next/navigation` (`useRouter().back()` · parent `replace`).

## 1. Back header · exit confirmation (`back-header` · `exit-confirm`)

<!-- file: src/components/common/BackHeader.tsx -->
```tsx
// src/components/common/BackHeader.tsx — every stacked screen · step flow uses only this. With no history entry (a deep link), go to the parent path
import { useNavigate, useLocation } from 'react-router';
import { useLeaveGuard } from './useLeaveGuard';

export function BackHeader(p: { title: string; parent: string; dirty?: boolean; right?: React.ReactNode }) {
  const nav = useNavigate(); const { key } = useLocation();
  const goBack = () => (key !== 'default' ? nav(-1) : nav(p.parent, { replace: true })); // on first entry the key is 'default'
  const guarded = useLeaveGuard(!!p.dirty, goBack);
  return (
    <header className="flex items-center h-12">
      <button type="button" aria-label="Back" className="min-w-11 min-h-11" onClick={guarded}>←</button>
      <h1 className="flex-1 truncate">{p.title}</h1>{p.right}
    </header>
  );
}
```

<!-- file: src/components/common/useLeaveGuard.ts -->
```ts
// src/components/common/useLeaveGuard.ts — ask only when dirty. The same confirmation for the back button · system back · tab close
import { useBlocker } from 'react-router';
import { useEffect } from 'react';
export function useLeaveGuard(dirty: boolean, go: () => void) {
  const blocker = useBlocker(dirty);
  useEffect(() => {
    if (blocker.state !== 'blocked') return;
    if (window.confirm('What you are writing will be lost. Leave?')) blocker.proceed(); else blocker.reset();
  }, [blocker]);
  useEffect(() => {
    if (!dirty) return; const h = (e: BeforeUnloadEvent) => e.preventDefault();
    window.addEventListener('beforeunload', h); return () => window.removeEventListener('beforeunload', h);
  }, [dirty]);
  return go;
}
```

`window.confirm` is a skeleton — if the design has a confirmation dialog, replace it with `ConfirmDialog` (based on §2 `Modal`, buttons named "Keep editing" / "Leave"). Implement the edge swipe directly only in a web app (added to the home screen) (`touchstart` at x < 24px, then 80px to the right).

<!-- file: src/components/common/BackHeader.test.tsx -->
```tsx
// src/components/common/BackHeader.test.tsx — back-header.1 · list → detail with createMemoryRouter
import { beforeAll, expect, it } from 'vitest';
import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { RouterProvider, createMemoryRouter } from 'react-router';
import { BackHeader } from './BackHeader';

// A data router (needed for useBlocker) attaches a signal to the Request on every navigation, and jsdom's AbortSignal is not accepted by Node's Request —
// only in tests, strip the signal (not needed in a real browser). Put it once in the project's test/setup.ts and every test that uses a router gets it
beforeAll(() => {
  const Base = globalThis.Request;
  globalThis.Request = class extends Base { constructor(input: RequestInfo | URL, init?: RequestInit) { super(input, init ? { ...init, signal: undefined } : init); } } as typeof Request;
});

it('back-header.1 pressing back goes to the previous screen', async () => {
  const user = userEvent.setup();
  const router = createMemoryRouter([{ path: '/', element: <p>List</p> }, { path: '/d', element: <BackHeader title="Detail" parent="/" /> }], { initialEntries: ['/', '/d'], initialIndex: 1 });
  render(<RouterProvider router={router} />); await user.click(screen.getByRole('button', { name: 'Back' }));
  expect(await screen.findByText('List')).toBeInTheDocument();
});
it('back-header.2 entering first by deep link goes to the parent path', async () => {
  const user = userEvent.setup();
  const router = createMemoryRouter([{ path: '/', element: <p>List</p> }, { path: '/d', element: <BackHeader title="Detail" parent="/" /> }], { initialEntries: ['/d'] });
  render(<RouterProvider router={router} />); await user.click(screen.getByRole('button', { name: 'Back' }));
  expect(await screen.findByText('List')).toBeInTheDocument();
});
```

## 2. Modal · sheet close (`close`)

<!-- file: src/components/common/Modal.tsx -->
```tsx
// src/components/common/Modal.tsx — every way to close (✕ · outside · Esc) is here. The native <dialog> gives the focus trap · Esc · blocking of the screen behind
import { useEffect, useRef } from 'react';
export function Modal(p: { open: boolean; title: string; onClose: () => void; children: React.ReactNode }) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => { const d = ref.current; if (!d) return; if (p.open && !d.open) d.showModal(); if (!p.open && d.open) d.close(); }, [p.open]);
  return (
    <dialog ref={ref} aria-labelledby="modal-title" onClose={p.onClose} onClick={(e) => { if (e.target === ref.current) p.onClose(); }}>
      <div className="flex"><h2 id="modal-title" className="flex-1">{p.title}</h2>
        <button type="button" aria-label="Close" className="min-w-11 min-h-11" onClick={p.onClose}>✕</button></div>
      {p.children}
    </dialog>
  );
}
```

A sheet (bottom sheet) lives in the same component as `variant="sheet"` (bottom-aligned + a drag-down pointer handler) — do not build a separate sheet component. jsdom does not implement `<dialog>.showModal`, so fill in `HTMLDialogElement.prototype.showModal = function () { this.open = true; }` and `close` in `test/setup.ts`.

<!-- file: src/components/common/Modal.test.tsx -->
```tsx
// src/components/common/Modal.test.tsx — close.1 the ✕ closes (return focus with trigger.focus() in onClose)
import { expect, it, vi } from 'vitest';
import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { Modal } from './Modal';

it('close.1 pressing ✕ closes it', async () => {
  const user = userEvent.setup(); const onClose = vi.fn();
  render(<Modal open title="Title" onClose={onClose}>Content</Modal>);
  await user.click(screen.getByRole('button', { name: 'Close' })); expect(onClose).toHaveBeenCalledOnce();
});
```

## 3. Tab bar (`tabbar`)

<!-- file: src/components/common/TabBar.tsx -->
```tsx
// src/components/common/TabBar.tsx — drawn in exactly one place, the top-level tab layout. Bottom safe area + aria-current
import { NavLink } from 'react-router';
export type Tab = { to: string; label: string; icon: React.ReactNode };
export function TabBar({ tabs }: { tabs: Tab[] }) {
  return (
    <nav aria-label="Main menu" className="fixed bottom-0 inset-x-0 flex bg-white" style={{ paddingBottom: 'env(safe-area-inset-bottom)' }}>
      {tabs.map((t) => (
        <NavLink key={t.to} to={t.to} end className={({ isActive }) => `flex-1 min-h-11 text-center ${isActive ? 'font-bold' : ''}`}>{t.icon}<span>{t.label}</span></NavLink>
      ))}
    </nav>
  );
}
```

The body layout uses `pb-[calc(3rem+env(safe-area-inset-bottom))]` so the tab bar does not cover the last element. `NavLink` gives the current tab `aria-current="page"` (`tabbar.1`: click another tab → only that link has `aria-current`).

## 4. Notification · states (`toast` · `states`)

There is one notification channel, the `sonner` (`toast`) this pack uses. Screens do not call `toast` directly, only `notify` — position · duration · de-duplication are in one place.

<!-- file: src/lib/notify.ts -->
```ts
// src/lib/notify.ts — toast.1~3. Success lasts 4 seconds, an error until dismissed (Infinity). The same id is merged
import { toast } from 'sonner';
export const notify = {
  success: (msg: string) => toast.success(msg, { id: msg, duration: 4000 }),
  error: (msg: string, retry?: () => void) =>
    toast.error(msg, { id: msg, duration: Infinity, closeButton: true, action: retry ? { label: 'Try again', onClick: retry } : undefined }),
};
```

`<Toaster visibleToasts={3} />` goes once in `main.tsx`. The state components — `LoadingView` · `EmptyView` · `ErrorView` — are the `ListSkeleton` · `EmptyState` · `ErrorState` of loading-error-states.md (test them with the `states.1~5` scenarios). For the offline verdict, if `onlineManager.isOnline()` is false, show the connectivity message before `ErrorState`.

```tsx
// states.3 error → try again → success — skeleton: it leans on complete-example.md's TaskListPage · the msw server, so it is not a target of this pack's recipe run
it('states.3', async () => {
  const user = userEvent.setup(); server.use(http.get('*/api/tasks', () => HttpResponse.json({ error: { code: 'INTERNAL' } }, { status: 500 })));
  renderWithProviders(<TaskListPage />); await user.click(await screen.findByRole('button', { name: 'Try again' }));
  server.use(http.get('*/api/tasks', () => HttpResponse.json({ data: [], nextCursor: null })));
  expect(await screen.findByText(/Nothing to show/)).toBeInTheDocument();
});
```

## 5. Login (`login`)

The login screen takes only the provider buttons the input named, as a `providers` array (the array is the definition — do not fill in providers that are not there). Email login is `EmailField` + `PasswordField(mode="current")`. Submit locks the button with the `useMutation` `isPending` (one request).

```tsx
// login.5 double press — the mutation goes out only once — skeleton: LoginForm is built by the project (providers · field layout differ per input). Not a target of the recipe run
it('login.5', async () => {
  const user = userEvent.setup(); const login = vi.fn(() => new Promise(() => {}));
  render(<LoginForm onSubmit={login} />); await user.type(screen.getByLabelText('Email'), 'a@b.co'); await user.type(screen.getByLabelText('Password'), 'pw123456');
  const b = screen.getByRole('button', { name: 'Sign in' }); await user.dblClick(b); expect(login).toHaveBeenCalledTimes(1);
});
```

The failure wording is one only ("Incorrect email or password"), and `returnTo` passes through `safeReturnTo` (routing.md). When the session ends, send to login carrying the current path as `returnTo`.

## 6. Permission · camera · location (`permission` · `camera` · `location`)

On the web, permission is judged from `navigator.permissions.query` (assume `prompt` in browsers that do not support it) + the result of the real API call. The states are `undetermined | granted | denied | unavailable` (on the web a permanent denial is `denied` — browser-settings guidance).

<!-- file: src/device/useCamera.ts -->
```ts
// src/device/useCamera.ts — a real stream. Always turn it off when leaving the screen. Distinguishes denied · no device · not a secure connection
import { useCallback, useEffect, useRef, useState } from 'react';
export type CamState = 'idle' | 'live' | 'denied' | 'unavailable' | 'insecure';
export function useCamera() {
  const video = useRef<HTMLVideoElement>(null); const stream = useRef<MediaStream | null>(null); const [state, setState] = useState<CamState>('idle');
  const stop = useCallback(() => { stream.current?.getTracks().forEach((t) => t.stop()); stream.current = null; }, []);
  const start = useCallback(async () => {
    if (window.isSecureContext === false) return setState('insecure');   // permission.6 — on an http address the browser hides the camera API. That is not "no device"
    if (!navigator.mediaDevices?.getUserMedia) return setState('unavailable');
    try {
      stream.current = await navigator.mediaDevices.getUserMedia({ video: { facingMode: 'environment' } });
      if (video.current) video.current.srcObject = stream.current; setState('live');
    } catch (e) { setState((e as DOMException).name === 'NotFoundError' ? 'unavailable' : 'denied'); }
  }, []);
  useEffect(() => stop, [stop]);
  const snap = () => { const v = video.current!; const c = document.createElement('canvas'); c.width = v.videoWidth; c.height = v.videoHeight; c.getContext('2d')!.drawImage(v, 0, 0); return new Promise<Blob | null>((r) => c.toBlob(r, 'image/jpeg', 0.9)); };
  return { video, state, start, stop, snap };
}
```

On `denied` · `unavailable` · `insecure` ("available only over a secure connection (https)"), show the reason message and a `<input type="file" accept="image/*" capture="environment">` alternative — do not lay down a sample photo. Location is a `useLocation()` of the same shape: `navigator.geolocation.getCurrentPosition(ok, err, { timeout: 10000 })`, distinguishing the error codes (1 denied · 2 off · 3 timeout) and giving the manual-entry path along with them. Both work only on https or localhost — check `isSecureContext` before calling and, if it is false, the state is `insecure` (on an http address location returns code 1 and is misread as "denied" · permission.6).

<!-- file: src/device/useCamera.test.ts -->
```ts
// src/device/useCamera.test.ts — camera.5 cleanup · camera.4 denied — mock getUserMedia and check that the tracks are turned off
import { expect, it, vi } from 'vitest';
import { act, renderHook } from '@testing-library/react';
import { useCamera } from './useCamera';

it('camera.5 the stream is turned off when leaving the screen', async () => {
  const stop = vi.fn(); Object.assign(navigator, { mediaDevices: { getUserMedia: vi.fn().mockResolvedValue({ getTracks: () => [{ stop }] }) } });
  const { result, unmount } = renderHook(() => useCamera()); await act(() => result.current.start()); unmount(); expect(stop).toHaveBeenCalled();
});
it('permission.6 not a secure connection gives insecure (not no device)', async () => {
  vi.stubGlobal('isSecureContext', false); Object.assign(navigator, { mediaDevices: undefined });
  const { result } = renderHook(() => useCamera()); await act(() => result.current.start()); expect(result.current.state).toBe('insecure'); vi.unstubAllGlobals();
});
it('camera.4 denied gives denied', async () => {
  Object.assign(navigator, { mediaDevices: { getUserMedia: vi.fn().mockRejectedValue(new DOMException('', 'NotAllowedError')) } });
  const { result } = renderHook(() => useCamera()); await act(() => result.current.start()); expect(result.current.state).toBe('denied');
});
```

## Misuse list ① — per-screen implementation → shared component

| Habit | Current form |
| --- | --- |
| `<button onClick={() => navigate(-1)}>` in every screen | Use only `BackHeader`. A deep-link entry goes to `parent` |
| Outside-click · Esc handled separately per modal | One `Modal` (`<dialog>`) |
| A sample `<img>` on the camera screen and "Capture" | The real `<video>` of `useCamera`. Denied · none are status messages |

## Misuse list ② — confusable pairs

| What is often chosen wrongly | Exact conditions for applying it |
| --- | --- |
| `navigate(-1)` vs `navigate(parent)` | `-1` only when the user came from within the app. A deep-link · new-tab entry (`location.key === 'default'`) goes to the parent path |
| Calling `toast.error` directly vs `notify.error` | Screens use only `notify` — the policy that error notifications do not vanish lives there |
