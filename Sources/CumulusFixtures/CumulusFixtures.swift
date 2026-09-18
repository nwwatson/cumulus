/// The dummy app the framework's own tests build against (PRD §3) — Rails'
/// `test/dummy` application inside an engine.
///
/// Every template under this target's `views/` directory is compiled to Swift
/// by `CumulusTemplatePlugin` on every build, so `swift build` on CI exercises
/// discovery, the compiler tool and the generated code on macOS and Linux
/// alike; `CumulusFixturesTests` renders the result. Today it is the smallest
/// seed that proves the plugin — a page and the component it calls (#10); #11
/// grows it into a full app.
///
/// This file also keeps the target from ever being source-less: the rest of
/// its Swift is generated.
public enum CumulusFixtures {}
