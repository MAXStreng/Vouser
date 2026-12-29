import PhotosUI
import SwiftUI
import UIKit

struct ProfilePage: View {
    var activeTab: VouserTab = .profile
    let openAI: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("profileName") private var name = ""
    @AppStorage("profileBio") private var bio = ""
    @AppStorage("profileAvatar") private var avatar = Data()
    @State private var account = VouserAccountStore.shared
    @State private var companions = CompanionStore.shared
    @State private var showingGuestProfileAlert = false

    private var displayName: String {
        if let user = account.currentUser, !user.username.trimmed.isEmpty {
            return user.username
        }
        return name.trimmed.isEmpty ? L("游客", "Guest") : name.trimmed
    }

    private var displayBio: String {
        if let user = account.currentUser, !user.bio.trimmed.isEmpty {
            return user.bio
        }
        return bio.trimmed
    }

    var body: some View {
        let _ = LanguageManager.shared.current
        NavigationStack {
            GeometryReader { viewport in
                ScrollView {
                    VStack(spacing: 20) {
                        profileCard
                        membershipBanner
                        NavigationLink {
                            CompanionsListPage()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "person.2.fill")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(Palette.accent)
                                    .accessibilityHidden(true)
                                Text(L("旅行伙伴", "Companions")).font(.headline)
                                Spacer()
                                if companions.totalBadgeCount > 0 {
                                    Text("\(companions.totalBadgeCount)")
                                        .font(.caption2.bold().monospacedDigit())
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(Palette.danger, in: .capsule)
                                }
                                chevron
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 15)
                            .frame(minHeight: 52)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 23))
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
            .tabPageTitle(VouserTab.profile.title, openAI: openAI)
            .alert("需要登录", isPresented: $showingGuestProfileAlert) {
                Button("取消", role: .cancel) {}
                Button("立即登录") {
                    account.showingAuthSheet = true
                }
            } message: {
                Text("未登录（游客状态）无法进入编辑个人资料，请先登录账号。")
            }
        }
    }

    @ViewBuilder
    private var profileCard: some View {
        if account.isAuthenticated {
            NavigationLink {
                ProfileEditor(avatar: $avatar)
            } label: {
                profileCardBody
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
        } else {
            Button {
                showingGuestProfileAlert = true
            } label: {
                profileCardBody
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
        }
    }

    private var profileCardBody: some View {
        HStack(spacing: 14) {
            ProfileAvatar(data: avatar, name: displayName, size: 62)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(displayName)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if account.isAuthenticated, !account.uid.isEmpty {
                        Text("UID \(account.uid)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Palette.muted)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Palette.surface.opacity(0.85), in: .capsule)
                            .overlay {
                                Capsule().strokeBorder(Palette.edge, lineWidth: 0.66)
                            }
                    } else {
                        Text("游客")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Palette.amber)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Palette.amber.opacity(0.14), in: .capsule)
                    }
                }
                if !displayBio.isEmpty {
                    Text(displayBio)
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

    private var membershipBanner: some View {
        Button {
            if account.isAuthenticated {
                account.presentMembershipGate(nil)
            } else {
                account.showingAuthSheet = true
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: account.isMember ? "crown.fill" : "sparkles")
                    .font(.headline)
                    .foregroundStyle(account.isMember ? Palette.amber : Palette.accent)
                    .frame(width: 36, height: 36)
                    .background((account.isMember ? Palette.amber : Palette.accent).opacity(0.14), in: .rect(cornerRadius: 11))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(account.isMember ? L("Vouser Pro 会员", "Vouser Pro") : L("Vouser Pro 会员", "Vouser Pro"))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Palette.ink)
                        if !account.isMember {
                            Text("三天免费试用")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Palette.amber)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Palette.amber.opacity(0.14), in: .capsule)
                        }
                    }
                    if account.isMember, let remaining = account.currentUser?.membershipRemainingText {
                        Text(remaining)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Palette.amber)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                chevron
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Palette.muted)
            .accessibilityHidden(true)
    }
}

struct ProfileAvatar: View {
    var data: Data
    var name: String = ""
    var size: CGFloat = 62

    var body: some View {
        Group {
            if let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if !name.trimmed.isEmpty {
                Text(String(name.trimmed.prefix(1)).uppercased())
                    .font(size > 80 ? .largeTitle.weight(.bold) : .title2.weight(.bold))
                    .foregroundStyle(Palette.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.accent.opacity(0.14), in: .circle)
            } else {
                Image(systemName: "person.fill")
                    .font(size > 80 ? .largeTitle.weight(.semibold) : .title2.weight(.semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.accent.opacity(0.12), in: .circle)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}

struct ProfileEditor: View {
    @Binding var avatar: Data
    @Environment(\.dismiss) private var dismiss
    @State private var account = VouserAccountStore.shared

    @State private var isEditing = false
    @State private var draftUsername = ""
    @State private var draftBio = ""
    @State private var draftAvatar = Data()

    @State private var showingAvatarMenu = false
    @State private var showingPhotoPicker = false
    @State private var selection: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var cameraIssue: CameraPermission.Issue?
    @State private var cropRequest: ImageCropRequest?
    @State private var photoFailed = false
    @State private var saveError: String?

    private var currentUsername: String {
        account.currentUser?.username ?? (UserDefaults.standard.string(forKey: "profileName") ?? "")
    }

    private var currentBio: String {
        account.currentUser?.bio ?? (UserDefaults.standard.string(forKey: "profileBio") ?? "")
    }

    private var canEditUsernameThisMonth: Bool {
        account.currentUser?.canEditUsernameThisMonth ?? true
    }

    private var liveUsernameError: String? {
        guard isEditing else { return nil }
        if draftUsername.trimmed == currentUsername { return nil }
        if !canEditUsernameThisMonth {
            return L("本月已修改过一次用户名，下个自然月可再次修改。", "Username already changed this month.")
        }
        return UsernameValidator.validate(draftUsername)
    }

    private var canSave: Bool {
        if account.isBusy { return false }
        if draftUsername.trimmed != currentUsername {
            if !canEditUsernameThisMonth { return false }
            if UsernameValidator.validate(draftUsername) != nil { return false }
        }
        return true
    }

    var body: some View {
        let _ = LanguageManager.shared.current
        ScrollView {
            VStack(spacing: 22) {
                // Centered top avatar alone; tapping opens Upload / Take Photo menu
                VStack(spacing: 10) {
                    Button {
                        showingAvatarMenu = true
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            ProfileAvatar(data: isEditing ? draftAvatar : avatar,
                                          name: isEditing ? draftUsername : currentUsername,
                                          size: 98)
                                .overlay {
                                    Circle().strokeBorder(Palette.accent.opacity(0.32), lineWidth: 2)
                                }
                            Image(systemName: "camera.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(Palette.buttonFill, in: .circle)
                                .overlay {
                                    Circle().strokeBorder(Palette.surface, lineWidth: 2)
                                }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("更换头像")

                    if !account.uid.isEmpty {
                        Text("UID \(account.uid)")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Palette.muted)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .glassEffect(.regular, in: .capsule)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 12)

                if isEditing {
                    editCard
                } else {
                    displayCard
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 30)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .background { TravelBackground() }
        .navigationTitle("个人资料")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isEditing)
        .toolbar {
            if isEditing {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        withAnimation(.snappy(duration: 0.22)) {
                            loadFromAccount()
                            saveError = nil
                            isEditing = false
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task { await commitSave() }
                    }
                    .disabled(!canSave)
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("编辑") {
                        withAnimation(.snappy(duration: 0.22)) {
                            loadFromAccount()
                            saveError = nil
                            isEditing = true
                        }
                    }
                }
            }
        }
        .onAppear { loadFromAccount() }
        .confirmationDialog("更换头像", isPresented: $showingAvatarMenu, titleVisibility: .visible) {
            Button("上传头像") { showingPhotoPicker = true }
            Button("拍摄新头像") { showingCamera = true }
            Button("取消", role: .cancel) {}
        }
        .photosPicker(isPresented: $showingPhotoPicker, selection: $selection, matching: .images)
        .task(id: selection) {
            guard let selection else { return }
            defer { self.selection = nil }
            if let data = try? await selection.loadTransferable(type: Data.self),
               let uiImage = UIImage(data: data) {
                cropRequest = ImageCropRequest(image: uiImage, style: .circle)
            } else {
                photoFailed = true
            }
        }
        .nativeCameraCapture(isPresented: $showingCamera, issue: $cameraIssue) { image in
            cropRequest = ImageCropRequest(image: image, style: .circle)
        }
        .fullScreenCover(item: $cropRequest) { request in
            ImageCropperSheet(
                image: request.image,
                style: request.style,
                onCancel: { cropRequest = nil },
                onComplete: { cropped in
                    cropRequest = nil
                    if let compressed = ImportedPhoto.optimizedData(cropped, maximumSize: 320, preserveDetail: false) {
                        if isEditing {
                            draftAvatar = compressed
                        } else {
                            avatar = compressed
                            draftAvatar = compressed
                        }
                    } else {
                        photoFailed = true
                    }
                }
            )
        }
        .alert("提示", isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button("好", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
        .alert("无法读取这张照片", isPresented: $photoFailed) {
            Button("好", role: .cancel) {}
        }
    }

    // Read-only static display card (non-input box style)
    private var displayCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("用户名")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.muted)
                    Spacer()
                    Text(canEditUsernameThisMonth
                         ? L("本月可修改 1 次", "1 edit available this month")
                         : L("本月已修改", "Edited this month"))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(canEditUsernameThisMonth ? Palette.accent : Palette.muted)
                }
                Text(currentUsername.isEmpty ? L("未设置", "Not set") : currentUsername)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Palette.ink)
            }

            Divider().overlay(Palette.edge)

            VStack(alignment: .leading, spacing: 6) {
                Text("个人简介")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                Text(currentBio.isEmpty ? L("暂无简介", "No bio yet") : currentBio)
                    .font(.body)
                    .foregroundStyle(currentBio.isEmpty ? Palette.muted : Palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .travelPanel(radius: 24)
    }

    // Edit mode using floating-label fields
    private var editCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            FloatingLabelField(
                title: canEditUsernameThisMonth
                    ? L("用户名（仅字母数字中文，最多 8 字）", "Username (letters/digits/CJK, max 8)")
                    : L("用户名（本月已修改过一次）", "Username (already changed this month)"),
                text: $draftUsername,
                autocapitalization: .never,
                disableAutocorrection: true,
                maxLength: UsernameValidator.maxLength,
                errorText: liveUsernameError,
                isDisabled: !canEditUsernameThisMonth
            )

            FloatingLabelField(
                title: L("个人简介（选填）", "Bio (Optional)"),
                text: $draftBio,
                axis: .vertical,
                lineLimit: 3...6,
                maxLength: 160
            )
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .travelPanel(radius: 24)
    }

    private func loadFromAccount() {
        draftUsername = currentUsername
        draftBio = currentBio
        draftAvatar = avatar
    }

    private func commitSave() async {
        saveError = nil
        if let err = await account.updateProfile(username: draftUsername, bio: draftBio) {
            saveError = err
            return
        }
        avatar = draftAvatar
        withAnimation(.snappy(duration: 0.22)) {
            isEditing = false
        }
    }
}
