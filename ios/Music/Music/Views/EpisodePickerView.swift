// 用途：番剧合集选集面板。只展示集号、标题、时长和当前状态，确认后按现有队列逐集下载。
import SwiftUI

struct EpisodePickerView: View {
    @EnvironmentObject private var service: ConversionService
    @Environment(\.dismiss) private var dismiss
    let season: BangumiSeason
    @State private var selected: Set<Int> = []
    @State private var didInitialize = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    header
                }
                Section {
                    ForEach(season.episodes) { episode in
                        row(episode)
                    }
                } header: {
                    HStack {
                        Text("选集")
                        Spacer()
                        Button("全选") { selectAllAvailable() }
                            .font(.caption)
                            .buttonStyle(.borderless)
                        Button("清空") { selected.removeAll() }
                            .font(.caption)
                            .buttonStyle(.borderless)
                    }
                }
            }
            .navigationTitle("选择要下载的集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("下载 \(selected.count) 集") { confirm() }
                        .disabled(selected.isEmpty)
                }
            }
            .task { initializeSelection() }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            AsyncImage(url: season.coverURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "headphones")
                    .foregroundStyle(.secondary)
            }
            .frame(width: 56, height: 76)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(season.title)
                    .font(.headline)
                    .lineLimit(2)
                Text("共 \(season.episodes.count) 集")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private func row(_ episode: BangumiEpisode) -> some View {
        let state = service.state(forEpisodeID: episode.id)
        let isSelected = selected.contains(episode.id)
        let disabled = state == .downloaded || state == .running
        return Button {
            guard !disabled else { return }
            if isSelected { selected.remove(episode.id) } else { selected.insert(episode.id) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(episode.displayTitle)
                        .font(.body)
                        .foregroundStyle(disabled ? .secondary : .primary)
                        .lineLimit(1)
                    Text(subtitle(for: episode, state: state))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func subtitle(for episode: BangumiEpisode, state: ConversionService.ExistingState?) -> String {
        var parts: [String] = []
        if let duration = episode.durationSec, duration > 0 {
            let total = Int(duration.rounded())
            parts.append(String(format: "%d:%02d", total / 60, total % 60))
        }
        switch state {
        case .downloaded: parts.append("已在资料库")
        case .running: parts.append("正在下载")
        case .deleted: parts.append("下过又删了")
        case nil: break
        }
        if let badge = episode.badge, !badge.isEmpty { parts.append(badge) }
        return parts.joined(separator: " · ")
    }

    private func initializeSelection() {
        guard !didInitialize else { return }
        didInitialize = true
        selected = Set(season.episodes.filter { service.state(forEpisodeID: $0.id) == nil }.map(\.id))
    }

    private func selectAllAvailable() {
        selected = Set(season.episodes.filter { service.state(forEpisodeID: $0.id) == nil }.map(\.id))
    }

    private func confirm() {
        let ids = selected
        Task {
            await service.enqueueSeasonEpisodes(season, episodeIDs: ids)
            dismiss()
        }
    }
}
