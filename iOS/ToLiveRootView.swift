import SwiftUI

struct ToLiveRootView: View {
    @AppStorage("appLanguage") private var languageCode = AppLanguage.simplifiedChinese.rawValue
    @AppStorage("appearanceMode") private var appearanceMode = AppAppearance.system.rawValue
    @Environment(\.colorScheme) private var systemColorScheme
    @State private var tab: AppTab = .convert

    private var language: AppLanguage {
        AppLanguage(rawValue: languageCode) ?? .simplifiedChinese
    }

    private var preferredColorScheme: ColorScheme? {
        AppAppearance(rawValue: appearanceMode)?.colorScheme
    }

    private var activeColorScheme: ColorScheme {
        preferredColorScheme ?? systemColorScheme
    }

    var body: some View {
        TabView(selection: $tab) {
            ToLiveiOSView()
                .tabItem { Label(language.t("convert"), systemImage: "livephoto") }
                .tag(AppTab.convert)

            DiscoverView(language: language)
                .tabItem { Label(language.t("discover"), systemImage: "safari") }
                .tag(AppTab.discover)

            ProfileView(language: language, languageCode: $languageCode, appearanceMode: $appearanceMode)
                .tabItem { Label(language.t("me"), systemImage: "person.crop.circle") }
                .tag(AppTab.me)
        }
        .tint(AppTheme.accent(for: activeColorScheme))
        .preferredColorScheme(preferredColorScheme)
    }
}

private enum AppTab { case convert, discover, me }

private enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum AppTheme {
    static func primary(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? .white.opacity(0.94)
            : Color(red: 0.03, green: 0.14, blue: 0.30)
    }

    static func secondary(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? .white.opacity(0.68)
            : Color(red: 0.12, green: 0.29, blue: 0.49)
    }

    static func accent(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? .cyan
            : Color(red: 0.00, green: 0.36, blue: 0.70)
    }

    static func surface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? .white.opacity(0.08)
            : .white.opacity(0.68)
    }

    static func border(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? .white.opacity(0.18)
            : Color(red: 0.17, green: 0.39, blue: 0.62).opacity(0.26)
    }

    static func disabled(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? .white.opacity(0.38)
            : Color(red: 0.12, green: 0.29, blue: 0.49).opacity(0.48)
    }
}

private struct DiscoverView: View {
    let language: AppLanguage
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    ScreenCalibrationView(language: language)
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(AppTheme.accent(for: colorScheme))
                            .frame(width: 44, height: 44)
                            .background(AppTheme.accent(for: colorScheme).opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(language.t("calibrate")).font(.headline)
                            Text(language.t("calibration_detail"))
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.secondary(for: colorScheme))
                        }
                    }.padding(.vertical, 6)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle(language.t("discover"))
        }
    }
}

private struct ProfileView: View {
    let language: AppLanguage
    @Binding var languageCode: String
    @Binding var appearanceMode: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        Image("ToLiveMascot")
                            .resizable()
                            .scaledToFill()
                            .frame(width: 54, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("ToLive").font(.headline)
                            Text(language.t("membership")).font(.subheadline).foregroundStyle(AppTheme.accent(for: colorScheme))
                        }
                    }
                    .padding(.vertical, 5)
                }

                Section(language.t("account")) {
                    Label(language.t("account_detail"), systemImage: "person.crop.circle")
                }

                Section(language.t("settings")) {
                    Picker(language.t("appearance"), selection: $appearanceMode) {
                        ForEach(AppAppearance.allCases) { option in
                            Text(language.t(option.rawValue)).tag(option.rawValue)
                        }
                    }
                    Picker(language.t("language"), selection: $languageCode) {
                        ForEach(AppLanguage.allCases) { option in
                            Text(option.name).tag(option.rawValue)
                        }
                    }
                }

                Section(language.t("about")) {
                    LabeledContent(language.t("version"), value: "1.0.0")
                    NavigationLink {
                        PrivacyPolicyView(language: language)
                    } label: {
                        Label(language.t("privacy"), systemImage: "hand.raised.fill")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle(language.t("me"))
        }
    }
}

private struct PrivacyPolicyView: View {
    let language: AppLanguage
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(language.t("privacy_detail"))
                    .font(.headline)
                    .foregroundStyle(AppTheme.accent(for: colorScheme))
                Text(language.t("privacy_policy_body"))
                    .font(.body)
                    .foregroundStyle(AppTheme.secondary(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
        }
        .background(AppBackground())
        .navigationTitle(language.t("privacy"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AppBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let colors: [Color] = colorScheme == .dark
            ? [Color(red: 0.02, green: 0.03, blue: 0.08), Color(red: 0.05, green: 0.1, blue: 0.16)]
            : [Color(red: 0.93, green: 0.97, blue: 1), Color(red: 0.84, green: 0.92, blue: 1)]
        LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
    }
}
