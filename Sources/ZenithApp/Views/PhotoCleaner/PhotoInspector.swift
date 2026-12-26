import SwiftUI
import UniformTypeIdentifiers
import ZenithCore

struct PhotoInspector: View {
    @ObservedObject var model: PhotoCleanerModel

    private var title: String {
        switch model.layer {
        case .preview: String(localized: "Quick Look")
        case .compare: String(localized: "Compare")
        case .confirmation(let scope): scope.label
        default: String(localized: "Review")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button { model.back() } label: {
                    Label("Back", systemImage: "chevron.left")
                }.buttonStyle(PhotoActionStyle())
                Text(title).font(.title2.bold())
                Spacer()
                if model.page == .comparison || model.page.isCatalog {
                    Label("Read only", systemImage: "lock.fill").foregroundStyle(.secondary)
                }
            }.padding(18)
            Divider()
            switch model.layer {
            case .preview:
                if let item = model.current {
                    photo(item, keeper: model.currentGroup.flatMap { model.keeper($0) }?.id == item.id)
                        .padding(20)
                }
            case .compare:
                if let group = model.currentGroup, let keeper = model.keeper(group), let item = model.current {
                    HStack(spacing: 20) {
                        photo(keeper, keeper: true)
                        photo(item, keeper: false)
                    }.padding(16)
                    Divider()
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 10) {
                            ForEach(group.members.filter { $0.id != keeper.id }) { other in
                                Button { model.candidate(other.id) } label: {
                                    PhotoThumbnail(model: model, item: other).frame(width: 82, height: 54)
                                        .overlay {
                                            if item.id == other.id { RoundedRectangle(cornerRadius: 13).strokeBorder(.tint, lineWidth: 3) }
                                        }
                                }.buttonStyle(.plain).accessibilityLabel(other.label)
                                    .accessibilityAddTraits(item.id == other.id ? .isSelected : [])
                            }
                        }.padding(.horizontal, 16)
                    }.frame(height: 74)
                }
            case .review: review(only: nil)
            case .confirmation(let scope): review(only: scope)
            case .grid: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func photo(_ item: PhotoAsset, keeper: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            PhotoThumbnail(model: model, item: item, large: true).frame(minHeight: 130)
                .accessibilityLabel(item.label)
            HStack {
                Text(item.label).lineLimit(1).truncationMode(.middle).font(.headline).help(item.label)
                Spacer()
                if model.reviewingGroups {
                    if keeper && model.policy.mayKeep(item.id) {
                        Label("Keep", systemImage: "checkmark.shield.fill").foregroundStyle(.green)
                    } else if model.policy.mayKeep(item.id) {
                        Button("Keep this photo") { model.keep(item.id) }
                    }
                    if model.policy.maySelect(item.id) {
                        Toggle("Selected", isOn: Binding(get: { model.policy.selected.contains(item.id) },
                                                          set: { _ in model.toggle(item.id) }))
                    }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if let group = model.currentGroup, let match = model.match(group) {
                        PhotoEvidence(model: model, match: match, item: item)
                    }
                    Text(item.location).textSelection(.enabled)
                    HStack {
                        Text(item.photoDate?.formatted(date: .abbreviated, time: .shortened) ?? String(localized: "Unknown"))
                        Text(verbatim: "·")
                        Text(item.sizeLabel)
                        Text(verbatim: "·")
                        Text(dimensions(item))
                        Text(verbatim: "·")
                        Text(item.details.format.flatMap { UTType($0)?.preferredFilenameExtension?.uppercased() }
                             ?? String(localized: "Unknown"))
                    }.font(.callout).foregroundStyle(.secondary)
                    if model.policy.ambiguous.contains(item.id), item.id.scope == .files {
                        Label("Possible Photos reference", systemImage: "lock.fill").font(.callout)
                    }
                    if let protection = item.protection {
                        Label(protection, systemImage: "lock.fill").font(.callout)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 84)
        }
    }

    private func dimensions(_ item: PhotoAsset) -> String {
        guard let width = item.details.width, let height = item.details.height else { return String(localized: "Unknown") }
        return "\(width) × \(height)"
    }

    private func review(only scope: PhotoRemovalScope?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.page == .similar {
                Label("These photos differ. Review each original before removing it.", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline).foregroundStyle(.orange)
            }
            if let scope {
                switch scope {
                case .files:
                    Text("Move these photos to the Trash?").font(.title2.bold())
                    Text("Tags are not merged. Links from unread Photos libraries cannot be checked.")
                case .library:
                    Text("Remove these photos from Apple Photos?").font(.title2.bold())
                    Text("With iCloud Photos, removal affects all synced devices. Albums, captions and edits are not merged.")
                }
                if !model.canSubmit {
                    Label("Preview only. No photos will be removed.", systemImage: "info.circle").foregroundStyle(.secondary)
                }
            } else {
                Text("Review each source separately. After a change, review the remaining photos again.")
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(model.sections.filter { scope == nil || scope == $0.scope }) { section in
                        HStack {
                            Text(section.scope.label).font(.headline)
                            Text(section.targets.count, format: .number)
                            Text(photoSize(section.bytes)).foregroundStyle(.secondary)
                            Spacer()
                            if scope == nil {
                                Button("Review source") { model.confirm(section.scope) }.buttonStyle(PhotoActionStyle())
                            }
                        }
                        ForEach(section.targets) { item in
                            Divider()
                            HStack {
                                PhotoLine(model: model, item: item)
                                if scope == nil {
                                    Button { model.toggle(item.id) } label: {
                                        Label("Deselect", systemImage: "minus.circle").labelStyle(.iconOnly)
                                    }.help("Deselect")
                                }
                            }
                            if let id = model.policy.keeper(for: item.id), let keeper = model.asset(id) {
                                HStack {
                                    Label("Keep", systemImage: "checkmark.shield").foregroundStyle(.green)
                                    Text(keeper.details.path ?? keeper.label).textSelection(.enabled)
                                }.font(.callout).padding(.leading, 76)
                            }
                        }
                    }
                }.padding(.vertical, 8)
            }
            if let scope {
                HStack {
                    Spacer()
                    Button("Cancel") { model.back() }.keyboardShortcut(.cancelAction)
                    if model.canSubmit, let id = model.approvalID {
                        Button(role: .destructive) {
                            Task { await model.approve(id) }
                        } label: {
                            Text(scope == .files ? String(localized: "Move to Trash") : String(localized: "Remove from Photos"))
                        }
                    }
                }.controlSize(.large)
            }
        }.padding(20)
    }
}
