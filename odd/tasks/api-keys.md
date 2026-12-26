# API keys

Manage several API keys (create, rename, rotate, delete) instead of the single iPhone Wallet token, and show each key's alias in its expenses.
Branch: `yxd99/api-keys`, PR to `release/1.1.0` (created from `main`) · Delivery: single-pr · Tests: `flutter test`, `flutter analyze` · Design: `docs/design/api-keys/*.dc.html` (approved 2026-12-25).
App only. The migration and the edge function belong to the session `api-keys-supabase` (repo `perfinance-supabase`).

## Specs

- S1 Global keys: "seria mejor globalizarlo y no atarlo solo al wallet de iphone, como se envia como el Authorization header de una request https". Más gets its own "API keys" screen, with how to call the URL. The Apple Wallet screen no longer generates tokens; it links to API keys.
- S2 Management: "una gestión donde se pueda agregar mas api keys, rotarlas, eliminarlas".
- S3 Secret: "mismo flujo hoy en día que solo se ve 1 vez, ahora será con más control".
- S4 Edit: "la acción solo solo se podrá rotar o eliminar, no actualizar, el editar solo edita el alias o el name de la api key".
- S5 Prefix: "seria bueno agregar el alias en el egreso, actualmente es "[WALLET]:", propuesta "[{ALIAS}]:" y que se parsee a mayuscula siempre (incluyendo el input para guardarla". The server writes the prefix; the app shows the alias as the row marker.
- S6 Scope: "tu no tocas nada de supabase, solo la app".
- S7 Approved decisions: renaming does not change existing expenses; historic `[Wallet]:` expenses stay as they are; alias of 1 to 24 characters; at most 10 keys, not counting the legacy one; expenses sent without `card` keep today's behavior.

### Contract (RPC, authenticated session)

| RPC | Returns |
| --- | --- |
| `list_api_keys()` | rows: `id, alias, secret_hint?, created_at, rotated_at?, last_used_at?, is_legacy` |
| `create_api_key(p_alias, p_utc_offset_minutes)` | `id, alias, secret, secret_hint, created_at` |
| `rotate_api_key(p_id, p_utc_offset_minutes)` | `id, secret, secret_hint, rotated_at` |
| `rename_api_key(p_id, p_alias)` | `id, alias` |
| `delete_api_key(p_id)` | nothing |

`PostgrestException.message` carries the code: `invalid_alias`, `alias_taken`, `key_limit_reached`, `key_not_found`, `invalid_utc_offset`. The server normalizes the alias (NFC, trim, single inner spaces, uppercase), so the app shows the alias it returns. The secret is 64 hexadecimal characters.

### Assumptions

- A1 A hand-typed description such as `[CASA]: algo` looks like it came from a key. There is no column to tell them apart.
- A2 If the connection drops while creating, the key may exist with a secret nobody saw. The app reloads the list; if a new key with that alias is there, it closes the form and says: "La API key CASA quedó creada, pero no pudimos mostrártela. Rótala para obtener una nueva." This text is not in the mockup.
- A3 The secret stays selectable and wraps over several lines, because the real one is longer than the mockup's.
- A4 The dashboard's account detail keeps showing the full description with its prefix, as today.

## Tasks

| ID | Task | Specs | Agent | Depends on | Status | Commit |
| --- | --- | --- | --- | --- | --- | --- |
| T1 | Alias marker in Egresos | S5, S7 | mobile | none | done | 3362ab8 |
| T2 | API keys screen: list, create, see the secret once | S1, S2, S3, S5, S7 | mobile | T1 | done | 72d2361 |
| T3 | Rename, rotate and delete | S2, S3, S4, S7 | mobile | T2 | done | 3444c07 |
| T4 | Apple Wallet screen links to API keys, docs updated | S1, S5 | mobile | T3 | done | bf58c93 |
| T5 | Fixes from `reviewer` and `qa` | S2, S3, S5, S7 | mobile | T4 | done | 0eaaadf, c808853 |

Close: `reviewer` over the whole branch (secret handling, shared contract), `qa` on the finished flow, full `flutter analyze` and `flutter test`.

### Rules for every task

- UI text in neutral Colombian Spanish with "tú"; copy it exactly from the design. Code comments in Spanish.
- Colors and text styles from `context.colors` and the theme. Light and dark, 360 px wide, large text without overflow.
- Report errors with `ErrorReporter.capture(e, st, operation: 'api_keys.<action>')`. Never put the secret or a response body in `details`, logs, exceptions or routes.
- Test first where there is a clear expected result. No Supabase files, no SQLite schema change, no new dependencies, no git commands that write.
- Checks: the task's focused tests, then `flutter analyze`.

### T1 brief

- **Outcome**: an expense described `[CASA]: Panadería` shows the title "Panadería" and a "CASA" marker. `[Wallet]: Éxito` still shows "Wallet".
- **Files**: `lib/features/expenses/expense_list_formatting.dart`, `lib/features/expenses/expenses_screen.dart` (row at 617-665, `_WalletMarker` at 711), `test/features/expenses/expense_list_formatting_test.dart`, `test/features/expenses/expenses_screen_test.dart`.
- **Design**: `Egresos`, `Egresos360`, `EgresosOscuro`.
- **Decisions**: `ExpenseRowText` exposes `String? keyAlias` in place of `fromWallet`. Recognize a prefix only at the start, with 1 to 24 characters and no brackets inside, and only if it is all uppercase or exactly `Wallet`; anything else stays as plain text. Without a merchant, the title falls back to the account alias as today. A long alias truncates with an ellipsis and never pushes the amount out.
- **Out of scope**: the expense form, the dashboard, stored descriptions.

### T2 brief

- **Outcome**: from Más, the user opens API keys, sees their keys, creates one with an alias, and sees and copies its secret once.
- **Files**: new `lib/features/api_keys/` (model, service with provider, pure formatting and validation, screens) and `test/features/api_keys/`; `lib/core/router/app_router.dart` (`/api-keys`), `lib/features/more/more_screen.dart` (row above Apple Wallet), `test/features/home/home_shell_test.dart`.
- **Design**: `Main`, `MasOscuro`, `Lista`, `ListaOscuro`, `ListaSinDatos`, `Vacia`, `Cargando`, `ErrorCarga`, `SinConexion`, `Limite`, `CrearPrueba`, `CrearValido`, `CrearOscuro`, `Errores`, `Creando`, `CrearFalla`, `CrearLimite`, `CrearRepetido`, `Secreto`, `SecretoCopiado`, `SecretoOscuro`, `SecretoSalir`.
- **Decisions**:
  - An injectable service, like `SupabaseAccountService` in `lib/features/auth/account_service.dart`, so widget tests use a fake. 10-second timeout per call. Server codes map to a typed error; the UI never compares raw strings.
  - The list is a `FutureProvider.autoDispose`. Offline (`isOnlineProvider`) shows `SinConexion`, not the error state.
  - The input turns uppercase while typing and keeps the cursor in place. Validate locally (empty, length, brackets, control characters, repeated alias) and still handle the same errors from the server.
  - The limit counts only rows with `is_legacy = false`.
  - The secret lives only in the secret screen's memory. Open it with `Navigator.push`, never through a go_router path or `extra`. Leaving without copying, by "Listo" or system back, asks first.
  - Block double taps and dismissal while creating. Lost response: A2.
  - The row's "⋯" button arrives in T3. Move the copy row and section widgets that `wallet_shortcut_screen.dart` keeps private to a shared file only if both screens need them.
- **Out of scope**: rename, rotate, delete; the Apple Wallet screen's behavior.

### T3 brief

- **Outcome**: each key has a "⋯" menu with "Editar alias", "Rotar API key" and "Eliminar", all working.
- **Files**: `lib/features/api_keys/`, `test/features/api_keys/`.
- **Design**: `Acciones`, `Editar`, `EditarFalla`, `Rotar`, `Rotando`, `RotarFalla`, `RotarOscuro`, `SecretoRotada`, `Eliminar`, `Eliminando`, `EliminarFalla`, `NoExiste`.
- **Decisions**: reuse `RowActionsButton` (`lib/core/widgets/row_actions_button.dart`), the create form and the secret screen. Editing changes only the alias, and a key's own alias does not count as repeated. The dialog stays open with its error and "Reintentar" when a call fails. `key_not_found` shows `NoExiste` and reloads the list; on a delete retry it counts as deleted. Reload the list after every success and after an unconfirmed rotation or deletion.
- **Out of scope**: undo, bulk actions.

### T4 brief

- **Outcome**: the Apple Wallet screen explains the shortcut and links to API keys; it no longer generates tokens. The docs describe API keys.
- **Files**: `lib/features/wallet_shortcut/wallet_shortcut_screen.dart`, new `test/features/wallet_shortcut/`, `CLAUDE.md`, `PRODUCT.md`, `README.md`, `DESIGN.md`, `SECURITY.md`.
- **Design**: `Wallet`, `WalletOscuro`.
- **Decisions**: remove `_generate()` and the `create_shortcut_token` call. Card assignment keeps its behavior and its dropdown.
- **Out of scope**: onboarding text, which stays true.

### Release order

Migration, then edge function, then app. A push to `main` builds and publishes the Android APK, so this branch must not be merged until the migration is applied: until then the API keys screen can only show its error state.

## Log

- L1 (2026-12-25) "quiero hacer una gestión para las api keys, actualmente solo esta para la wallet de iphone, pero he visto que seria mejor globalizarlo y no atarlo solo al wallet de iphone, como se envia como el Authorization header de una request https, entonces me gustaria mejor hacer una gestión donde se pueda agregar mas api keys, rotarlas, eliminarlas, mismo flujo hoy en día que solo se ve 1 vez, ahora será con más control, y seria bueno agregar el alias en el egreso, actualmente es "[WALLET]:", propuesta "[{ALIAS}]:" y que se parsee a mayuscula siempre (incluyendo el input para guardarla, la acción solo solo se podrá rotar o eliminar, no actualizar, el editar solo edita el alias o el name de la api key, puedes trabajar en conjunto con la sesion api-keys-supabase que es el supabase del proyecto, para que genere las migraciones correspondientes, tu no tocas nada de supabase, solo la app"
- L2 (2026-12-25) Contract agreed with `api-keys-supabase`. That session reported the user's approval there of the alias length, the limit of 10 without the legacy key, and leaving existing expenses unchanged.
- L3 (2026-12-25) "apruebo": the mockup, with expenses sent without `card` working as today.
- L4 (2026-12-25) Plan written and shown to the user.
- L5 (2026-12-25) "Mejor crear una rama con la version, asi luego que pase todo y este listo, se pasa esa version a main (release)". Taken as approval of the plan with a different branch: all tasks go to `release/1.1.0`, and `pubspec.yaml` moves from 1.0.0 to 1.1.0 (new compatible feature; the number is our choice). The merge to `main` publishes the APK and stays the user's decision.
- L6 (2026-12-25) "Yo digo la rama x, y la rama release, entonces se hace el pr de x a release, luego en otros cambios se va llenando release, cuando ya est todo ok, se hace pr a main de release, release siempre sale de main". Corrects L5: the work stays on `yxd99/api-keys` and goes by PR to `release/1.1.0`, which collects other changes too and later goes by PR to `main`.
- L7 (2026-12-25) T1 done (3362ab8). RED observed by the agent; the parent read the diff and ran the 21 focused tests, all passing. `flutter analyze` as reported by the agent: 9 infos in untouched files. Dark mode and large text not checked on a device yet.
- L8 (2026-12-25) T2 done (72d2361). RED observed by the agent; the parent read the code and ran the focused tests: 54 passing. One correction in review: a secret returned after the sheet or its screen was gone (offline, deep link) was lost; it now always opens. Known limits: a deep link that arrives while the secret screen is open closes it without asking, and a session that expires during creation would show the secret over the login screen. Not run on a device or against the real server.
- L9 (2026-12-25) T3 done (3444c07). The parent read the code and ran the focused tests: 84 passing. The agent reported the full suite at 734 passing, 1 skipped; its RED was a compile failure (methods undefined), not failing assertions. Accepted differences: standard `AlertDialog` alignment, and an unchanged alias closes the form without a call. Found: the shared Android action sheet (`row_actions_button.dart`) overflows with three actions at 2x text on 360x640; its fix goes in its own commit next to T4. Not run on a device or against the real server.
- L10 (2026-12-25) T4 done (bf58c93); shared sheet overflow fixed (d004c9d), RED was "A RenderFlex overflowed by 148 pixels". The parent read both diffs and ran the full suite: 742 passing, 1 skipped; `flutter analyze`: 9 infos, none in touched files. After that run the parent removed the large-text workaround from the API keys test and put the SHA-256 statement back in README (migration 029 stores only the hash), then ran the focused tests again. Differences from the boards: the card row keeps its dropdown; the old step 6 is gone. Next: `reviewer` and `qa`. Not run on a device or against the real server.
- L11 (2026-12-25) Server side reported ready by `api-keys-supabase`, local only: nothing applied or deployed. Signatures, error codes and alias rules match the app. `schema.json` regenerated from that branch: same columns, `lastMigration` 023 to 029. Release stays blocked until the user approves and migration 029 and the function are live.
- L12 (2026-12-25) `reviewer`: no blockers, three advisories. To fix: a created key whose follow-up check also fails never shows the A2 notice; a failed reload after an action shows the old list with no message. Accepted as a known limit: a stalled first rotation that reaches the server after its retry invalidates the secret on screen; rotating again fixes it. Fixes wait for `qa` so they go together.
- L13 (2026-12-26) `qa`: no blockers; S1-S7 pass on the app side. An auth refresh keeps the secret screen, form and rotate dialog open. Accepted: 24 decomposed accents pasted count as 48; the rotate title breaks a long alias mid-word at 360 px with 2x text. Out of scope, also on `main`: the date filter row of Egresos (`expenses_screen.dart:225`) overflows 12 px at 360 px with 2x text and an empty list. T5 fixes, each with a test seen failing first:
  1. `api_key_form_sheet.dart`: after a create with no response whose `_wasCreated` check also failed, remember that alias and the ids known before that first attempt while the sheet is open. If a later attempt returns `alias_taken`, or the list then shows that alias under a new id, close and show the existing "quedó creada, pero no pudimos mostrártela" notice instead of the repeated alias error. An alias that already existed before the first attempt keeps the normal error.
  2. `api_keys_screen.dart`: when a reload fails and an old list is still held, show above it "No pudimos actualizar la lista. Puede estar desactualizada." with "Reintentar". Not while loading; it goes away after a successful reload. It must also show over an empty old list.
  3. `expenses_screen.dart` key marker: at 360 px with 2x text, `[CASA]: Éxito` must show CASA whole; a long alias must show readable leading characters and an ellipsis, never an empty box. No overflow, amount still whole; layout at 1x unchanged.
  4. Screen reader: the alias field is announced as "Alias", not as its hint. In "Cómo usarla" each row reads its own label together with its value and its copy button.
  5. Alias rules match migration 029 (`normalize_api_key_alias`): reject U+0001-001F, U+007F-009F, U+200B, U+200E, U+200F, U+2028-202E, U+2060-2069, U+FEFF and brackets; collapse U+0020, U+00A0, U+1680, U+2000-200A, U+202F, U+205F, U+3000 to one space and trim. ZWJ (U+200D) stays allowed, for emoji.
- L14 (2026-12-26) T5 done (0eaaadf, c808853). The parent read the diff and ran the full suite: 761 passing, 1 skipped; `flutter analyze`: 9 infos, none in touched files. The agent saw each test fail first. Difference from the brief: above 1.15x text the amount of every Egresos row moves under the account line. The date filter overflow also happens with a non-empty list. Pending: a real device, the real server, and the user's approval to push and open the PR to `release/1.1.0`.
