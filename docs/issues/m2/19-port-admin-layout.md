---
title: "Port: admin layout, flash and dashboard stub"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [11-sessions-and-flash, 12-csrf-protection, 18-port-admin-auth]
---
## Milestone & why now
M2. Every admin page renders inside the following, from
`layouts/admin.html.erb`:
- a sidebar (`layouts/_admin_sidebar_content.html.erb`);
- the shared flash partial, `layouts/shared/_flash.html.erb` with
  `variant: :admin`;
- `csrf_meta_tags`.

`admin/dashboard#show` is the admin root. Its real content (30-day
analytics) is M5. M2 renders a stub with recent posts, which is enough
to land on after sign-in.

## App-developer API
```html
<!-- app/views/layouts/admin.html -->
@template(title: String, currentUser: User)
<html> <head>{ context.csrfMetaTags }{ context.importmapTags } … </head>
<body> <AdminSidebar currentUser={ currentUser } /> <Flash variant={ .admin } /> @slot </body> </html>
```

## Rails analogue / deliberate divergence
The layouts and partials named above. Divergence: `admin_helper.rb`'s
class helpers (`admin_input_classes` and so on) become Swift helpers
in `app/helpers`, because templates cannot call Foundation (#166).

## Acceptance Criteria
- [ ] The admin layout renders:
  - a sidebar with **Home and Posts only**, plus the user menu with
    Sign out (`data-turbo-method="delete"`);
  - the flash notice and alert bars in Prose's admin variant markup
    and classes;
  - the CSRF meta tags.
- [ ] `GET /admin` signed in shows the dashboard stub: a heading and the
      five most recently updated posts linking to their edit pages.
- [ ] Sidebar links to unported sections (comments, subscribers,
      newsletters, settings, …) are **absent**, not dead.
- [ ] The admin Tailwind classes compile. The admin's CSS from
      `app/assets/tailwind` is ported only where these pages use it.
- [ ] A whole-document render test pins the layout, the way M1 pinned
      the public layout.

## Tests
prose-swift view and request tests.

## Out of scope
- Dashboard analytics (M5).
- The mobile sidebar toggle (`admin_sidebar_controller.js`) unless it
  is needed for the sidebar to be usable. Port it only if the desktop
  layout depends on it.
- The `admin_editor` full-screen layout (see draft 20).
