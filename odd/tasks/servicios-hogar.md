Household services: recurring bills with a due date, phone reminders and a link to expenses and automatic payments.
Branch: `yxd99/public-services`, base `9b2f118` · Delivery: local commits only; push and PRs (to `release/X.Y.Z`, then `main`) wait for the user · Tests: `flutter test --no-pub`, `flutter analyze --no-pub`.
Status: APPROVED 2026-12-29, in progress. Design (approved, 39 screens): `docs/design/servicios-hogar/*.dc.html`; its copy is final. Supabase work belongs to the session `public-services-supabase`; synced column names are provisional until it answers.

## Specs

- S1 A module of its own ("algo independiente que sea exlusivo"), entry in Más next to Auto-pagos. Basic services ("energia, gas, agua, internet") already exist, without a date, "pero que se pueda editar o eliminar". A deleted basic does not come back by itself; "Volver a poner los básicos" restores them.
- S2 A service has type, name, next due date, frequency (mensual, bimestral, trimestral, semestral, anual), and optionally an approximate value and a usual account. It can be paused ("Deja de avisar y de contar por pagar"). Contract or reference number: out of scope.
- S3 "estos son considerados tambien como egresos": registering a payment creates one expense linked to the service and its period, and moves the due date to the next period. **Exactly one expense per service and period**, also after a retry, pause, unlink, delete, changed amount or "No se cobró".
- S4 Editing or deleting a payment, here or in Egresos, changes the same expense. Deleting it makes its period payable again. Deleting a service never deletes expenses.
- S5 "mensaje push (notificacion) tambien de fecha maximo de pago": notifications scheduled on the phone, 3 days before, on the due date and the day after if still unpaid, 9:00 a. m., adjustable. The amount is hidden by default.
- S6 "hacer el vinculo directo" with Auto-pagos: from the service, create an automatic payment or link an existing one. The service then shows "Se cobra solo el 22" and has no Pagar button. The expense is created only by the automatic payments process.
- S7 "Valida si se hizo el pago": notification the day after the charge, 9:00 a. m. "Sí, se cobró" validates; "Fue otro valor" corrects the same expense; "No se cobró" removes that expense only and leaves the period unpaid; "Ahora no" keeps it in POR VALIDAR.
- S8 Unlink: delete the automatic payment or keep it apart, with a warning. Deleting the service asks about its automatic payment. Deleting only the automatic payment leaves a manual service. Past expenses always stay.
- S9 History chart: "que se vea y sepa a simple vista que gasto mas o menos segun el historico": up to 6 bars, difference in words, average line, unpaid periods as gaps outside the average. Never color alone. Exact values below.
- S10 Icon for Aseo: "una escobilla que identifica mejor de limpieza y no un bote de basura" (`Icons.cleaning_services_outlined`).
- S11 Services also appear in Mes (overdue or about to expire, and a section) and in Egresos ("Servicio · Débito" with the service icon).
- S12 Three existing defects of Auto-pagos are fixed: (a) a paused payment still creates expenses; (b) editing a paused payment reactivates it; (c) with two phones, the process can overwrite a correction made on the other one.
- S13 Data safety: everything works offline; existing rows survive the 17 to 18 upgrade; two phones do not duplicate basics or payments.

Out of scope: income, server push, contract number, any change in Supabase.

## Tasks

- [ ] T1 S12 Failing tests and fixes for the three defects · inline
- [ ] T2 S2,S3,S5,S9 Pure rules: periods and dates, history summary, reminder plan · inline
- [ ] T3 S1,S2,S13 Schema 18, model, repository, sync · inline · blocked for commit until column names are confirmed
- [ ] T4 S3,S4,S6,S7,S8 Payment and link rules on SQLite · inline · after T3
- [ ] T5 S1,S2,S4,S9,S10 List, form, payment sheet, detail with chart · inline · after T4
- [ ] T6 S6,S7,S8,S11 Link and validation flows; Más, Mes, Egresos, Auto-pagos · inline · after T5
- [ ] T7 S5,S7 Notifications: package, permissions, settings screen, scheduling · inline · after T4
- [ ] T8 all · independent `reviewer`, full suite and analyzer

## Log

- L1 2026-12-29 Original request, verbatim: "Quiero agregar sobre "Servicios" o pagos del hogar, normalmente se paga servicios publicos como energia, gas, agua, internet, etc, pero me gustaria algo mas completo y manejable, donde exista esa parte o ese modulo, donde se agregue un mensaje push (notificacion) tambien de fecha maximo de pago, los servicios anteriores son basicos pero que se pueda editar o eliminar, estos son considerados tambien como egresos, pero me gustaria que fuera justamente algo independiente que sea exlusivo y vincularlos a egresos, quiero primero un diseño para validar como queda y esperar confirmacion para hacer el feature"
- L2 2026-12-29 Design feedback, verbatim: "El icono de aseo (que es un trash) seria bueno mejor como una escobilla que identifica mejor de limpieza y no un bote de basura; me gusta la alerta sobre "Si se cobra solo y siempre por el mismo valor, regístralo mejor en Auto-pagos.", seria posible hacer el vinculo directo? o sea, al final es un gasto del hogar, pero si se agrega como auto-pago mejor, y asi se agregaria una alerta de recordatorio de "Valida si se hizo el pago" o algo similar; para el historico, seria bueno un diagrama, no solo mostrar "Diciembre: $xxxx, Noviembre: $xxxx, ...", me gustaria algo mas grafico para dar esa conciencia de que si hubo incremento o decremento, ya sea un grafico de barras, de lineas o algo mas amigable que se vea y sepa a simple vista que gasto mas o menos segun el historico;"
- L3 2026-12-29 Approval relayed by the coordinator, verbatim: "Aprobado, comienza el feature". It covers phone reminders, the four basics already created and the three fixes. Points without comment follow the mockup.
- L4 2026-12-29 Supabase, verbatim: "Todo lo que sea de supabase dile a la sesion/agente public-services-supabase". The list of needed fields went to the coordinator, who relays it.
- L5 Decision: the link to the automatic payment lives in the service, so there is at most one per service and old app versions neither see nor overwrite it. Services are marked as deleted, not removed, so history keeps name and icon. Ids of basics and of manual service payments are computed, so two phones produce the same row.
