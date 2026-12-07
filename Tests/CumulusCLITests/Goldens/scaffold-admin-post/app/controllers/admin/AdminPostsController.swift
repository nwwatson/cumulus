import CumulusCore
import CumulusData
import Vapor

extension Admin {
    /// Lists, shows, creates, edits and deletes posts. Rails analogue:
    /// `Admin::PostsController` from `bin/rails generate scaffold`.
    struct PostsController: Controller {
        func index(_ req: Request) async throws -> some AsyncResponseEncodable {
            render(AdminPostsIndex(posts: try await Post.all(on: req.db)))
        }

        func show(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
            render(AdminPostsShow(post: try await Post.find(\.id, id, on: req.db)))
        }

        func new(_ req: Request) async throws -> some AsyncResponseEncodable {
            render(AdminPostsNew(post: Post(), errors: []))
        }

        func create(_ req: Request) async throws -> FormOutcome {
            var post = Post()
            post.apply(try req.form(Post.Draft.self))
            do {
                try await post.create(on: req.db)
            } catch let failed as ValidationFailed<Post> {
                return .invalid(render(AdminPostsNew(post: post, errors: failed.errors.fullMessages)))
            }
            return .redirect(to: Routes.adminPosts.path(post.id), notice: "Post was successfully created.")
        }

        func edit(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
            render(AdminPostsEdit(post: try await Post.find(\.id, id, on: req.db), errors: []))
        }

        func update(_ req: Request, id: ObjectID) async throws -> FormOutcome {
            var post = try await Post.find(\.id, id, on: req.db)
            post.apply(try req.form(Post.Draft.self))
            do {
                try await post.save(on: req.db)
            } catch let failed as ValidationFailed<Post> {
                return .invalid(render(AdminPostsEdit(post: post, errors: failed.errors.fullMessages)))
            }
            return .redirect(to: Routes.adminPosts.path(post.id), notice: "Post was successfully updated.")
        }

        func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
            try await Post.find(\.id, id, on: req.db).delete(on: req.db)
            return .redirect(to: Routes.adminPosts.path(), notice: "Post was successfully destroyed.")
        }
    }
}
