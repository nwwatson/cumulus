import CumulusCore
import CumulusData
import Vapor

struct PostsController: Controller {
    // guide:begin show
    func show(_ req: Request, slug: String) async throws -> some AsyncResponseEncodable {
        let post = try await Post.find(\.slug, slug, on: req.db)
        return render(PostsShow(post: post))
    }
    // guide:end show
}
