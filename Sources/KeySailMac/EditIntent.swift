import KeySailCore

/// One operation owns its authorization, layout switch and undo policy.
/// Capitalization folded into a layout or spelling edit keeps that intent.
enum EditIntent: Equatable {
    case manual, caseChange, translation
    case early, layout, previousLayout, spelling, capitalization, substitution

    var feature: AppFeature {
        switch self {
        case .manual: .manualLayout
        case .caseChange: .caseChange
        case .translation: .translation
        case .early: .early
        case .layout, .previousLayout: .layout
        case .spelling: .spelling
        case .capitalization: .capitalization
        case .substitution: .substitution
        }
    }

    var readLimit: Int {
        switch self {
        case .translation: TranslationEditPlanner.maxResult
        case .caseChange: CaseEditPlanner.maxResult
        default: ManualEditPlanner.maxSelection
        }
    }

    var tokenEdit: Bool { self != .translation && self != .substitution && self != .caseChange }
    var changesLayout: Bool { self == .manual || self == .layout || self == .early }
    var learnsOnUndo: Bool { tokenEdit && self != .capitalization }
    func learnedLanguage(for edit: ManualEdit) -> InputLanguage {
        self == .spelling || self == .capitalization || self == .substitution ? edit.target : edit.target.opposite
    }
}
