---
name: app-ui
description: How to change what people see in Gluon.app - screens, dialogs, Settings, Home, copy, buttons, links, layout and accessibility - and keep the UI design reference and the rendered snapshots in step with it. Use when adding or editing a SwiftUI view, a dialog, a button or link, any text the app shows or its pt-BR translation, a snapshot scene, or when a screen overflows the window or its text is cut in Portuguese.
---

# App UI

Owning references: [design-language.md](references/design-language.md) (visual language, navigation, copy, error and
accessibility rules, the `--snapshot` command) and [screens.md](references/screens.md) (what each screen and dialog
shows and does). String mechanics are in [CONTRIBUTING.md](../../../CONTRIBUTING.md) ("Localization").

## Changing a screen or dialog

1. Read the screen's section in screens.md, and sections 1, 4 and 5 of design-language.md for a new element or text.
2. Look for an existing piece before writing one: `Gluon/Views/Components/`, `Gluon/Theme/`, and
   `Gluon/Views/Dialogs.swift`. A dialog is a case of `Presented` (`Gluon/Model/ModelTypes.swift`), shown by
   `ContentView`.
3. Add or update the scene of every state you touch in `Gluon/App/SnapshotScenes*.swift`: the empty, failed, disabled
   and in-progress states, not only the usual one.
4. Render the snapshots in English and in pt-BR and look at the images: nothing cut, overlapping or outside the window.
5. Update screens.md in the same commit, and design-language.md when a shared rule or component changes.

## Pitfalls

- The window has one fixed size. A row added to Settings pushes its last block out of view without any error; only the
  snapshot shows it.
- Portuguese runs longer than English, so a layout checked in English alone is not checked.
- Change `AppModel` without `withAnimation`; the view animates with `.animation(_:value:)`. SwiftUI can redraw between
  a `@Published` property's announcement and its new value, and the window then keeps the old screen, only some times.
- The list a dialog shows can change while it is open: `AppModel` refreshes the games when Gluon becomes active.
  Decide what the dialog does when its selected item goes away.
- A disabled button needs its reason in the text next to it.
- Do not promise in the text what the code fills in or does only sometimes.
- Snapshots render the views, not the packaged app: a change to window behavior, Finder or browser links is checked in
  the app that `components/app/build-app.sh` builds, and reported as not validated otherwise.
