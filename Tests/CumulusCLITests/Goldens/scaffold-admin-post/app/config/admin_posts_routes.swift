import CumulusCore

extension Routes {
    /// `/admin/posts`. Rails analogue:
    /// `namespace :admin do resources :posts end`.
    static let adminPosts = Resources(
        in: Namespace("admin"),
        index: Admin.PostsController.index,
        new: Admin.PostsController.new,
        create: Admin.PostsController.create,
        show: Admin.PostsController.show,
        edit: Admin.PostsController.edit,
        update: Admin.PostsController.update,
        destroy: Admin.PostsController.destroy)
}
