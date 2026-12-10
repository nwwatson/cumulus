import ArgumentParser
import Foundation

/// `cumulus g job <Name> [field specs…]`: writes `app/jobs/<Name>Job.swift`
/// and its test (ADR 0040 §10), then prints the line that lists the job in
/// `app.cumulus.queue.jobs`, as `g model` prints its `app.cumulus.models`
/// line.
///
/// Rails analogue: `bin/rails generate job SendNewsletter`. The divergences:
/// the arguments are typed fields (`newsletter:references`), not positional;
/// nothing existing is edited, so the registration is printed (ADR 0029
/// decision 5); and the field grammar is `g model`'s without modifiers (a
/// job has no indexes), without reserved names and with `bool?`.
struct GenerateJob: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "job",
        abstract: "Generate a background job and its test.",
        discussion: """
            Field specs are name[:type[?]]. Types: \
            \(FieldType.accepted.joined(separator: ", ")) (default string); ? makes the field \
            optional; references adds ID to the name and declares an ObjectID \
            (newsletter:references is newsletterID). A job has no modifiers. In zsh, quote a \
            spec that ends in ?: 'send_at:datetime?'. The job is listed in app.cumulus.queue.jobs \
            by hand; the step is printed.
            """
    )

    @Argument(help: "The job's name: SendNewsletter, SendNewsletterJob or send_newsletter.")
    var name: String

    @Argument(help: "Field specs: name[:type[?]].")
    var fields: [String] = []

    @Option(help: "Application directory; defaults to the current directory.")
    var directory: String = "."

    @OptionGroup var write: WriteOptions

    func validate() throws {
        _ = try write.policy()
        _ = try parsed()
    }

    func run() throws {
        let app = try Dev.applicationDirectory(directory)
        let (type, specs) = try parsed()
        let outcomes = try GeneratedFileWriter(app: app).write(
            Self.files(type, fields: specs), policy: write.policy())
        print(GeneratedFileWriter.report(outcomes, steps: Self.steps(type)), terminator: "")
    }

    /// The job's type and fields, or a usage error naming what is wrong.
    func parsed() throws -> (type: String, fields: [FieldSpec]) {
        do {
            return (
                try GeneratorNames.suffixedType(name, suffix: "Job"),
                try FieldSpec.parse(all: fields, for: .job)
            )
        } catch let error as GeneratorNameError {
            throw ValidationError(error.description)
        } catch let error as FieldSpecError {
            throw ValidationError(error.description)
        }
    }

    /// The two files `g job` writes: the job and its test.
    static func files(_ type: String, fields: [FieldSpec]) -> [GeneratedFile] {
        [
            GeneratedFile(path: JobEmitter.path(type), text: JobEmitter.job(type, fields: fields)),
            GeneratedFile(path: JobEmitter.testPath(type), text: JobEmitter.tests(type, fields: fields)),
        ]
    }

    /// The one step: listing the job in `app.cumulus.queue.jobs`.
    static func steps(_ type: String) -> [String] { [jobsStep(type)] }

    /// The line that lists `type` in a fresh app's `configure(_:)`.
    static func jobsLine(_ type: String) -> String { "app.cumulus.queue.jobs = [\(type).self]" }

    /// The registration step: the file, the setting and the exact line.
    static func jobsStep(_ type: String) -> String {
        "In app/config/configure.swift, add `import CumulusQueue` if it is missing, and add "
            + "\(type).self to `app.cumulus.queue.jobs`. An app that lists no jobs yet adds this line "
            + "to `configure(_:)`:\n\n        \(jobsLine(type))"
    }
}
