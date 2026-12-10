import PhotosUI
import SwiftUI
import SwiftData
import UIKit

struct ProfilePage: View {
    var activeTab: VouserTab = .profile
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("profileName") private var name = ""
    @AppStorage("profileBio") private var bio = ""
    @AppStorage("profileAvatar") private var avatar = Data()

    var body: some View {
        let _ = LanguageManager.shared.current
        NavigationStack {
            GeometryReader { viewport in
                ScrollView {
                    VStack(spacing: 24) {
                        profileLink
                        TravelToolCards()
                        NavigationLink {
                            VouserSettingsPage()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "gearshape")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(Palette.accent)
                                    .accessibilityHidden(true)
                                Text("设置").font(.headline)
                                Spacer()
                                chevron
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 15)
                            .frame(minHeight: 52)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 23))
                    }
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 18)
                    .frame(minHeight: viewport.size.height, alignment: .top)
                }
            }
            .tabSlideTransition(activeTab: activeTab, ownTab: .profile, reduceMotion: reduceMotion)
            .background { TravelBackground() }
            .tabPageTitle(VouserTab.profile.title)
        }
        .modelContainer(for: [TravelNote.self, WalletDocument.self, TravelExpense.self])
    }

    private var profileLink: some View {
        NavigationLink {
            ProfileEditor(name: name, bio: bio, avatar: avatar) { updatedName, updatedBio, updatedAvatar in
                name = updatedName
                bio = updatedBio
                avatar = updatedAvatar
            }
        } label: {
            HStack(spacing: 14) {
                ProfileAvatar(data: avatar)
                VStack(alignment: .leading, spacing: 4) {
                    Text("个人资料")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Palette.muted)
                    Text(name.isEmpty ? L("旅行者", "Traveler") : name)
                        .font(.title2.weight(.bold))
                    if !bio.isEmpty {
                        Text(bio)
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                chevron
            }
            .padding(16)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Palette.muted)
            .accessibilityHidden(true)
    }
}

private struct ProfileAvatar: View {
    var data: Data

    var body: some View {
        Group {
            if let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "person.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.accent.opacity(0.12), in: .circle)
            }
        }
        .frame(width: 62, height: 62)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}

private struct ProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var bio: String
    @State private var avatar: Data
    @State private var selection: PhotosPickerItem?
    @State private var photoFailed = false
    @State private var showingCamera = false
    @State private var cameraIssue: CameraPermission.Issue?
    var save: (String, String, Data) -> Void

    init(name: String, bio: String, avatar: Data, save: @escaping (String, String, Data) -> Void) {
        _name = State(initialValue: name)
        _bio = State(initialValue: bio)
        _avatar = State(initialValue: avatar)
        self.save = save
    }

    var body: some View {
        Form {
            Section("头像") {
                HStack(spacing: 16) {
                    ProfileAvatar(data: avatar)
                    VStack(alignment: .leading, spacing: 10) {
                        PhotosPicker(selection: $selection, matching: .images) {
                            Label(selection == nil ? L("选择头像", "Choose Photo") : L("正在读取照片", "Loading Photo..."), systemImage: "photo")
                        }
                        .disabled(selection != nil)
                        Button {
                            CameraPermission.requestAndPresent(
                                onReady: { showingCamera = true },
                                onIssue: { cameraIssue = $0 }
                            )
                        } label: {
                            Label(L("现场拍摄头像", "Take Photo"), systemImage: "camera")
                        }
                        .disabled(selection != nil)
                        if !avatar.isEmpty {
                            Button("移除头像", role: .destructive) { avatar = Data() }
                                .disabled(selection != nil)
                        }
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.vertical, 5)
            }
            Section("个人资料") {
                TextField("昵称", text: $name, prompt: Text("旅行者"))
                TextField("个人简介（选填）", text: $bio, axis: .vertical)
                    .lineLimit(2...4)
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background { TravelBackground() }
        .navigationTitle("个人资料")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    save(name.trimmed, bio.trimmed, avatar)
                    dismiss()
                }
                .disabled(selection != nil)
            }
        }
        .task(id: selection) {
            guard let selection else { return }
            let data = try? await selection.loadTransferable(type: Data.self)
            guard !Task.isCancelled else { return }
            if let data, let thumbnail = ImportedPhoto.optimizedData(data, maximumSize: 240, preserveDetail: false) {
                avatar = thumbnail
            } else {
                photoFailed = true
            }
            self.selection = nil
        }
        .alert("无法读取这张照片", isPresented: $photoFailed) {
            Button("好", role: .cancel) {}
        }
        .nativeCameraCapture(isPresented: $showingCamera, issue: $cameraIssue) { image in
            if let thumbnail = ImportedPhoto.optimizedData(image, maximumSize: 240, preserveDetail: false) {
                avatar = thumbnail
            } else {
                photoFailed = true
            }
        }
    }
}

