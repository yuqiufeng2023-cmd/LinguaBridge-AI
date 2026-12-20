import AVFoundation
import SwiftUI
import UIKit

@MainActor struct VoicePickerView: View {
  @State private var locale = "it-IT"
  @State private var refresh = UUID()

  @StateObject private var speech = SpeechController()
  var body: some View {
    Form {
      Section("语言") {
        Picker("选择语言", selection: $locale) { ForEach(Language.all) { Text($0.name).tag($0.id) } }
      }
      Section("系统语音") {
        Picker(
          "朗读声音",
          selection: Binding(
            get: {
              let value = UserDefaults.standard.string(forKey: SpeechVoices.key(locale)) ?? ""
              return SpeechVoices.available(locale: locale).contains { $0.identifier == value }
                ? value : ""
            },
            set: {
              UserDefaults.standard.set($0, forKey: SpeechVoices.key(locale))
              refresh = UUID()
            })
        ) {
          Text("系统默认").tag("")
          ForEach(SpeechVoices.available(locale: locale), id: \.identifier) { v in
            Text("\(v.name) · \(v.language)").tag(v.identifier)
          }
        }.id(refresh)
        Button {
          speech.speak(sample, locale: locale)
        } label: {
          Label("试听语音", systemImage: "speaker.wave.2")
        }
        Button("停止试听") { speech.stopPlayback() }
        Text("仅使用已安装的系统语音；更多声音可在 iOS 设置的辅助功能中下载。此设置不影响云端实时语音。 ").font(.caption).foregroundColor(
          .secondary)
      }
    }.navigationTitle("朗读声音").onChange(of: locale) { _, _ in
      speech.stopPlayback()
      refresh = UUID()
    }.onDisappear { speech.stopPlayback() }
  }
  var sample: String {
    switch locale {
    case "it-IT": return "Buongiorno, come posso aiutarla?"
    case "zh-CN", "zh-TW": return "你好，很高兴认识你。"
    case "en-US": return "Hello, how can I help you?"
    case "fr-FR": return "Bonjour, comment allez-vous ?"
    case "de-DE": return "Guten Tag, wie geht es Ihnen?"
    case "es-ES": return "Hola, ¿cómo está?"
    case "pt-PT": return "Olá, como está?"
    case "ja-JP": return "こんにちは、はじめまして。"
    case "ko-KR": return "안녕하세요, 반갑습니다."
    case "ar-SA": return "مرحبا، كيف حالك؟"
    case "ur-PK": return "سلام، آپ کیسے ہیں؟"
    case "ru-RU": return "Здравствуйте, как дела?"
    default: return "Hello"
    }
  }
}
@MainActor struct PhraseBookView: View {
  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var store: Store
  @State private var query = ""
  private struct Draft: Identifiable {
    let phrase: SavedPhrase
    let expected: SavedPhrase?
    var id: UUID { phrase.id }
  }
  @State private var draft: Draft?
  @State private var mutationError = ""
  @StateObject private var speech = SpeechController()
  let local: Language
  let remote: Language
  let initial: SavedPhrase?
  let use: (SavedPhrase) -> Void
  var body: some View {
    NavigationStack {
      List {
        Section {
          Button {
            let phrase = initial ?? .init(title: "", original: "", translated: "", from: local.id, to: remote.id)
            draft = .init(phrase: phrase, expected: store.phrases.first { $0.id == phrase.id })
          } label: {
            Label(initial == nil ? "添加短语" : "保存当前双语内容", systemImage: "plus.circle.fill")
          }.disabled(store.phrases.count >= 300)
          Text("短语存储在本机，使用已保存的译文无需 API 调用。 ").font(.caption).foregroundColor(.secondary)
        }
        if !mutationError.isEmpty {
          Text(mutationError).font(.footnote).foregroundStyle(.orange)
        }
        ForEach(SavedPhrase.filtered(store.phrases, query: query)) { p in
          VStack(alignment: .leading, spacing: 9) {
            Text(p.title).font(.headline)
            Text(p.original)
            Text(p.translated).foregroundColor(.blue)
            HStack {
              Button {
                speech.speak(p.translated, locale: p.to)
              } label: {
                Image(systemName: "speaker.wave.2")
              }.accessibilityLabel("朗读译文")
              Button {
                UIPasteboard.general.string = p.translated
              } label: {
                Image(systemName: "doc.on.doc")
              }.accessibilityLabel("复制译文")
              Spacer()
              Button("编辑") { draft = .init(phrase: p, expected: p) }
              Button("使用") {
                speech.stopPlayback()
                use(p)
                dismiss()
              }.disabled(
                !((p.from == local.id && p.to == remote.id)
                  || (p.from == remote.id && p.to == local.id)))
            }.buttonStyle(.borderless)
          }.padding(.vertical, 4).swipeActions {
            Button("删除", role: .destructive) {
              switch store.deletePhrase(p) {
              case .success: mutationError = ""
              case .failure(let failure): mutationError = failure == .persistence
                ? "删除未保存，原有短语仍保留，请检查配置或储存空间后重试。" : "该短语已变化，请核对列表后重试删除。"
              }
            }
          }
        }
      }.searchable(text: $query, prompt: "搜索短语").navigationTitle("常用短语").toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
      }.sheet(item: $draft) { editing in
        PhraseEditor(phrase: editing.phrase) { updated in
          store.savePhrase(updated, expected: editing.expected)
        }
      }.onDisappear { speech.stopPlayback() }
    }
  }
}
@MainActor struct PhraseEditor: View {
  @Environment(\.dismiss) private var dismiss
  @State private var phrase: SavedPhrase
  @State private var saveError = ""
  let save: @MainActor (SavedPhrase) -> Result<Void, PhraseBookMutation.Failure>
  init(phrase: SavedPhrase, save: @escaping @MainActor (SavedPhrase) -> Result<Void, PhraseBookMutation.Failure>) {
    _phrase = State(initialValue: phrase)
    self.save = save
  }
  var body: some View {
    NavigationStack {
      Form {
        Section("短语名称") { TextField("名称", text: $phrase.title) }
        Section("原文") {
          Picker("语言", selection: $phrase.from) {
            ForEach(Language.all) { Text($0.name).tag($0.id) }
          }
          TextEditor(text: $phrase.original).frame(minHeight: 90)
        }
        Section("译文") {
          Picker("语言", selection: $phrase.to) { ForEach(Language.all) { Text($0.name).tag($0.id) } }
          TextEditor(text: $phrase.translated).frame(minHeight: 90)
        }
        if !saveError.isEmpty {
          Section { Text(saveError).font(.footnote).foregroundStyle(.orange) }
        }
      }.navigationTitle("编辑短语").toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("保存") {
            switch save(phrase) {
            case .success: dismiss()
            case .failure(let failure): saveError = failure.message
            }
          }.disabled(!phrase.valid)
        }
      }
    }.interactiveDismissDisabled(!saveError.isEmpty)
  }
}
