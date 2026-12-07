import CumulusCore

extension Routes {
    /// `/gadgets`. Rails analogue: `resources :gadgets`.
    static let gadgets = Resources(
        index: GadgetsController.index,
        new: GadgetsController.new,
        create: GadgetsController.create,
        show: GadgetsController.show,
        edit: GadgetsController.edit,
        update: GadgetsController.update,
        destroy: GadgetsController.destroy)
}
