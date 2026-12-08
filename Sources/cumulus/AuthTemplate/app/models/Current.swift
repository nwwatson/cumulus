import CumulusCore

/// What the rest of one request can read without passing it along.
/// Rails analogue: a `Current` class on `ActiveSupport::CurrentAttributes`.
///
/// Each value is a `RequestLocal`: a filter sets it and the action and its
/// page read it. Reading one that was never set traps (ADR 0029 §3). Add
/// your own beside the ones `cumulus g auth` adds in `Current+Authentication.swift`.
enum Current {}
