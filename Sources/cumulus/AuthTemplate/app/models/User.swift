import CumulusCore
import CumulusData
import Foundation
import Vapor

/// Someone who can sign in to the admin. Rails analogue: the `User` model
/// `bin/rails generate authentication` writes, with `has_secure_password`
/// and Prose's password and email rules.
///
/// **The password.** Only its bcrypt digest is stored. `password` and
/// `passwordConfirmation` hold what a form typed, for the validations to
/// check: set them with `setPassword(_:confirmation:using:)`, which also
/// hashes, then `create` or `save`. `beforeSave` sets both back to `nil`,
/// and a `nil` optional is left out of the document, so the plain text
/// never reaches the database. Rails hashes in `password=`; here hashing
/// is `async` and needs the request's hasher, so it is a method you call
/// before the write.
///
/// An empty password is ignored, as Rails' `password=` ignores `""`: on
/// create it is "can't be blank", on update the stored digest is kept, and
/// it never signs in.
///
/// `insert(on:)` runs no hooks and no validations, so it would store a
/// `password` that is set. Use `create(on:)` for users from a form. A seed
/// writes through `firstOrInsert`, which inserts and whose closure is
/// synchronous: it passes a ready digest to the initializer, from
/// `app.password.hash`, and leaves `password` `nil`. Because nothing
/// normalizes on `insert`, a seed passes the email as it is stored
/// (`User.normalize`: trimmed, lowercase); a mixed-case email inserts
/// cleanly and can never sign in, as `authenticate` looks up the
/// normalized form.
///
/// The email is trimmed and lowercased before it is checked, so the unique
/// index on the stored value makes it unique in any letter case.
@Model("users")
struct User {
    /// What a user may do. The first user, made by setup, is an `admin`.
    enum Role: String, Codable, Sendable {
        case admin, writer
    }

    var id: ObjectID
    var email: String
    var displayName: String
    var passwordDigest: String
    var role: Role
    /// The password typed into a form, until the write. Never stored.
    var password: String?
    /// The confirmation typed beside it, until the write. Never stored.
    var passwordConfirmation: String?
    var createdAt: Date
    var updatedAt: Date

    static var indexes: [Index<User>] { [Index(\.email, unique: true)] }

    static var validations: [ValidationRule<User>] {
        [
            .presence(\.displayName),
            .presence(\.email),
            .format(\.email, User.emailFormat),
            .unique(\.email),
            .custom { user, errors, write in User.checkPassword(user, &errors, write) },
        ]
    }

    /// Ruby's `URI::MailTo::EMAIL_REGEXP`, which Prose checks emails with.
    /// Computed, because `Regex` is not `Sendable`.
    static var emailFormat: Regex<Substring> {
        #/[a-zA-Z0-9.!#$%&'*+\/=?^_`{|}~-]+@[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*/#
    }

    mutating func beforeValidation(_ write: WriteContext) async throws {
        email = Self.normalize(email)
    }

    mutating func beforeSave(_ write: WriteContext) async throws {
        password = nil
        passwordConfirmation = nil
    }
}

extension User {
    /// A new user. With no `passwordDigest` it has no password yet: call
    /// `setPassword` before `create`. A seed passes a ready digest from
    /// `app.password.hash` instead.
    init(displayName: String, email: String, role: Role, passwordDigest: String = "") {
        let now = Date()
        self.init(
            id: ObjectID(), email: email, displayName: displayName, passwordDigest: passwordDigest,
            role: role,
            password: nil, passwordConfirmation: nil, createdAt: now, updatedAt: now)
    }

    /// Sets the typed password and confirmation for the validations, and
    /// the digest from `hasher`: `req.passwordHasher` in a controller,
    /// `app.cumulus.passwordHasher` in tests. Rails analogue:
    /// `user.password = …` with `has_secure_password`.
    ///
    /// An empty `plain` changes nothing, as Rails' `password=` ignores
    /// `""`: `create` then reports "can't be blank", and a `save` keeps the
    /// stored digest.
    mutating func setPassword(
        _ plain: String, confirmation: String?, using hasher: AsyncPasswordHasher
    ) async throws {
        guard !plain.isEmpty else { return }
        password = plain
        passwordConfirmation = confirmation
        passwordDigest = try await hasher.hash(plain).get()
    }

    /// `email` as it is stored: trimmed and lowercased.
    static func normalize(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The user with `login`'s email and password, or `nil`. An unknown
    /// email still hashes the password once, at the same cost, so the time
    /// taken does not reveal which emails exist (ADR 0029 §4). An empty
    /// password is `nil` at once, before any lookup or hashing, for every
    /// email alike. Rails analogue:
    /// `User.authenticate_by(email_address:, password:)`, which also
    /// returns `nil` for a blank password.
    static func authenticate(_ login: Login, on req: Request) async throws -> User? {
        guard !login.password.isEmpty else { return nil }
        let hasher = req.passwordHasher
        guard let user = try await User.where(\.email == normalize(login.email)).first(on: req.db) else {
            _ = try await hasher.hash(login.password).get()
            return nil
        }
        return try await hasher.verify(login.password, created: user.passwordDigest).get() ? user : nil
    }

    /// Prose's password rules and the three `has_secure_password` adds:
    /// required on create, at most 72 bytes (bcrypt ignores the rest), and
    /// matching its confirmation. As in Rails, those three come before the
    /// complexity errors. The complexity rules apply only when a
    /// password is given, so a `save` without one keeps the digest.
    /// `setPassword` ignores an empty password, so one is "can't be blank"
    /// on create and keeps the digest on update.
    static func checkPassword(_ user: User, _ errors: inout ValidationErrors<User>, _ write: WriteContext) {
        guard let password = user.password, !password.isEmpty else {
            if write.operation == .create { errors.add(\.password, "can't be blank") }
            return
        }
        if password.utf8.count > 72 {
            errors.add(\.password, "is too long (maximum is 72 bytes)")
        }
        if let confirmation = user.passwordConfirmation, confirmation != password {
            errors.add(\.passwordConfirmation, "doesn't match Password")
        }
        let scalars = password.unicodeScalars
        let upper: ClosedRange<Unicode.Scalar> = "A"..."Z"
        let lower: ClosedRange<Unicode.Scalar> = "a"..."z"
        let digit: ClosedRange<Unicode.Scalar> = "0"..."9"
        if password.count < 12 {
            errors.add(\.password, "is too short (minimum is 12 characters)")
        }
        if !scalars.contains(where: upper.contains) {
            errors.add(\.password, "must include an uppercase letter")
        }
        if !scalars.contains(where: lower.contains) {
            errors.add(\.password, "must include a lowercase letter")
        }
        if !scalars.contains(where: digit.contains) {
            errors.add(\.password, "must include a number")
        }
        if !scalars.contains(where: { !upper.contains($0) && !lower.contains($0) && !digit.contains($0) }) {
            errors.add(\.password, "must include a symbol")
        }
    }

    /// What the sign-in form sends. Rails analogue: `params.permit(:email_address, :password)`.
    struct Login: Decodable, Sendable {
        var email: String
        var password: String
    }

    /// What the setup form sends. Rails analogue:
    /// `params.require(:user).permit(:display_name, :email, :password, :password_confirmation)`.
    struct Setup: Decodable, Sendable {
        var displayName: String
        var email: String
        var password: String
        var passwordConfirmation: String
    }
}
