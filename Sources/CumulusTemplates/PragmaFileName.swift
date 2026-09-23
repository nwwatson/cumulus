/// The file name the build tool writes into a generated view's
/// `#sourceLocation(file:)` pragmas: the view path with every `/` replaced by
/// `.` (`posts/show.html` → `posts.show.html`,
/// `admin/posts/show.html` → `admin.posts.show.html`).
///
/// Rails analogue: none directly — ERB templates are compiled at runtime and
/// their backtraces carry the template's real path. The divergence is forced
/// by swiftc, not chosen:
///
/// A pragma's file name becomes the `#fileID` of the code under it, and
/// `#fileID` is `Module/<last path component>`. Two views whose paths share a
/// last component (`posts/show.html`, `users/show.html` — every Rails-shaped
/// app has several `show.html`) make swiftc warn "`#sourceLocation` directive
/// produces '#fileID' string of 'App/show.html', which conflicts with
/// '#fileID' strings produced by other paths in the module". Measured with
/// Swift 6.4: the warning fires unconditionally under `-c` (batch and
/// whole-module; silent under `-typecheck`), once *per pragma* — a view with
/// thirty interpolations warns thirty times — and belongs to no diagnostic
/// group, so `-Wwarning`/`-Werror <group>` cannot touch it and only
/// `-suppress-warnings` (which silences every warning) would. Any real path —
/// absolute, package-relative or view-relative — therefore turns an ordinary
/// app's build into a wall of warnings, so the pragma carries a *virtual* name
/// whose last component is unique.
///
/// The dotted spelling is exactly as injective as `TemplateTypeName.derive`:
/// a root-level file literally named `posts.show.html` would collide here, but
/// it already collides on the type name `PostsShow`, which Swift reports as a
/// redeclaration. The one exception is a `layouts/` view: `layouts/public.html`
/// (`Layouts.Public`) and a root-level `layouts.public.html` (`LayoutsPublic`)
/// differ in type but share a pragma name, which costs a `#fileID` warning,
/// not an error. `SourceLocationTests` pins that the spelling compiles under
/// `-c` with no `#fileID` warning, and that a raw view path does warn.
///
/// The trade: swiftc's errors inside a template expression name
/// `posts.show.html:2:…`, which is not a file on disk, while the template
/// compiler's own diagnostics (`TemplateCompiler.diagnosticsFile`) carry the
/// template's real absolute path and stay editor-clickable. Do not "fix" this
/// back to a real path.
public enum PragmaFileName {
    /// Derives the pragma file name for a view path relative to the views
    /// root.
    public static func derive(fromViewPath path: String) -> String {
        String(path.map { $0 == "/" ? "." : $0 })
    }
}
