import ArchivisteCore
import SwiftUI

/// One file in the batch: its name, where it stands, then what can be done with it.
/// The name is the main line whatever the phase; what it was before, the status and the chips
/// are secondary. Not selectable: a click on it must not turn it into a blank highlight.
struct ItemCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let item: Item
    @State private var editing = false
    @State private var draft = ""

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            icon
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .fontWeight(item.phase == .proposed || item.phase == .done ? .semibold : .regular)
                        .foregroundStyle(item.phase == .waiting ? .secondary : .primary)
                        .lineLimit(2).truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer(minLength: 8)
                    Text(status)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                if let before {
                    Text("was “\(before)”")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                content
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.opacity(item.phase == .waiting ? 0.5 : 1), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .accessibilityElement(children: .contain)
    }

    /// The file as it is called now, or as it will be once the proposal is applied.
    private var title: String {
        switch item.phase {
        case .proposed: item.suggestion?.name ?? item.originalName
        case .done, .cancelled: item.url.lastPathComponent
        default: item.originalName
        }
    }

    /// Its first name, when the title shows another one.
    private var before: String? {
        title == item.originalName ? nil : item.originalName
    }

    @ViewBuilder private var icon: some View {
        switch item.phase {
        case .waiting: Image(systemName: "clock").foregroundStyle(.secondary)
        case .reading, .analyzing: ProgressView().controlSize(.small)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .proposed: Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange)
        case .unchanged: Image(systemName: "equal.circle").foregroundStyle(.secondary)
        case .cancelled: Image(systemName: "arrow.uturn.backward.circle").foregroundStyle(.secondary)
        case .skipped: Image(systemName: "minus.circle").foregroundStyle(.orange)
        case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }

    private var status: String {
        switch item.phase {
        case .waiting: return model.paused ? String(localized: "paused") : String(localized: "waiting")
        case .reading: return String(localized: "reading…")
        case .analyzing: return String(localized: "analyzing…")
        case .proposed: return String(localized: "to review")
        case .unchanged: return String(localized: "already well named")
        case .cancelled: return String(localized: "undone")
        case .skipped(let why): return why
        case .failed: return String(localized: "error")
        case .done: return item.took.map { String(format: "%.1f s", $0) } ?? ""
        }
    }

    @ViewBuilder private var content: some View {
        switch item.phase {
        case .failed(let msg):
            Text(msg).font(.subheadline).foregroundStyle(.red).textSelection(.enabled)
        case .proposed, .done:
            if editing {
                HStack {
                    TextField("New name", text: $draft).textFieldStyle(.roundedBorder)
                        .onSubmit(commit)
                    Button("OK", action: commit).keyboardShortcut(.defaultAction)
                    Button("Cancel") { editing = false }
                }
            } else {
                actions
            }
        case .skipped, .unchanged, .cancelled:
            HStack {
                Spacer()
                ruleButton
            }
            .buttonStyle(.bordered)
        default:
            EmptyView()
        }
    }

    /// "Files like this one: rename and file them so" — opens the Rules window on a drafted rule.
    private var ruleButton: some View {
        Button("Create Rule…", systemImage: "text.badge.plus") {
            model.makeRule(from: item.url, suggestion: item.suggestion, originalName: item.originalName,
                           dated: item.dating != nil)
            openWindow.main(model: model)  // makeRule already chose the Rules page
        }
        .help("A rule for files named like this one: where to file them and how to name them")
    }

    /// Real buttons, icon and text; in a narrow window they shrink to icons (each keeps its tooltip).
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            actionRow.labelStyle(.titleAndIcon)
            actionRow.labelStyle(.iconOnly)
        }
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            ForEach(item.suggestion?.chips ?? [], id: \.self) { chip in
                Chip(chip)
            }
            Spacer(minLength: 8)
            if item.phase == .proposed {
                Button("Edit", systemImage: "pencil", action: startEditing)
                    .help("Change the proposed name before renaming")
                Button("Skip", systemImage: "xmark") { model.skip(item) }
                    .help("Leave this file as is")
                Button(item.suggestion?.match == nil ? String(localized: "Rename") : String(localized: "File"),
                       systemImage: "checkmark") { model.apply(item, name: title) }
                    .buttonStyle(.borderedProminent)
                    .help("Apply this name (the original is backed up)")
            } else {
                Button("Edit", systemImage: "pencil", action: startEditing)
                    .help("Change the name given")
                Button(String(localized: "undo-rename", defaultValue: "Undo", comment: "Undo a rename (not Cancel)"),
                       systemImage: "arrow.uturn.backward") {
                    model.undo(item)
                }
                    .help("Restore the original name and folder")
                Button(String(localized: "reveal-short", defaultValue: "Show in Finder", comment: "Short button revealing a file"),
                       systemImage: "folder") { model.reveal(item.url) }
                    .help("Show the file in the Finder")
                ruleButton
            }
        }
        .buttonStyle(.bordered)
    }

    private func startEditing() {
        draft = (title as NSString).deletingPathExtension
        editing = true
    }

    private func commit() {
        editing = false
        model.apply(item, name: draft)
    }
}
