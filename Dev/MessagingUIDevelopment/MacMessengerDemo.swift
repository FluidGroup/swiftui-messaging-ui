#if os(macOS)
import MessagingUI
import SwiftUI

@main
struct MacMessengerDemo: App {
  var body: some Scene {
    WindowGroup("Lake trip") {
      Conversation()
        .frame(minWidth: 320, minHeight: 320)
    }
    .defaultSize(width: 540, height: 640)
  }
}

private struct Message: Identifiable, Equatable {
  let id: Int
  let text: String
  let outgoing: Bool
  let timestamp: Date
  var hasPhoto = false

  static func history(endingAt end: Int, before date: Date) -> [Self] {
    let conversation = [
      "Are we still on for Saturday?",
      "Yes! I checked the forecast and it should be clear by sunrise. We’ll have a great view across the lake.",
      "What time should we leave?",
      "How about 5:30? I can pick you up at the station.",
      "Perfect. I’ll bring the camera and a thermos of coffee.",
      "I found a little spot on the north shore. There’s a path through the trees all the way down to the water.",
      "Was that where you took the photo last time?",
      "Yes, just before the mist lifted.",
    ]
    return ((end - 24)..<end).map { id in
      let index = (id % conversation.count + conversation.count) % conversation.count
      return Message(
        id: id,
        text: conversation[index],
        outgoing: index % 2 == 1,
        timestamp: date.addingTimeInterval(Double(id - end) * 60),
        hasPhoto: index == 7
      )
    }
  }
}

private struct Conversation: View {
  @State private var messages = Message.history(endingAt: 0, before: .now)
  @State private var position = TiledScrollPosition(scrollsToBottomOnReplace: true)
  @State private var draft = ""
  @State private var awayFromBottom = false

  var body: some View {
    VStack(spacing: 0) {
      TiledView(items: messages, scrollPosition: $position, makeInitialState: { _ in false }) {
        Bubble(item: $0)
      }
      .prependLoader(.loader(perform: {
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }
        prependHistory()
      }) {
        ProgressView().controlSize(.small).padding()
      })
      .additionalContentInset(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
      .onTiledScrollGeometryChange { geometry in
        awayFromBottom = geometry.pointsFromBottom > 80
      }
      .overlay(alignment: .bottomTrailing) {
        if awayFromBottom {
          Button {
            position.scrollTo(edge: .bottom)
          } label: {
            Label("Jump to latest", systemImage: "arrow.down")
          }
          .padding()
        }
      }
      Divider()
      HStack {
        Button {
          send(photo: true)
        } label: {
          Label("Send sample photo", systemImage: "photo")
            .labelStyle(.iconOnly)
        }
        .help("Send a photo that loads after one second")
        TextField("Message", text: $draft)
          .textFieldStyle(.roundedBorder)
          .onSubmit { send(photo: false) }
        Button("Send") { send(photo: false) }
          .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      .padding(12)
    }
    .toolbar {
      Button("Load earlier messages", systemImage: "clock.arrow.circlepath") {
        prependHistory()
      }
    }
  }

  private func prependHistory() {
    guard let first = messages.first else { return }
    messages.insert(contentsOf: Message.history(endingAt: first.id, before: first.timestamp), at: 0)
  }

  private func send(photo: Bool) {
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard photo || !text.isEmpty else { return }
    let id = (messages.last?.id ?? -1) + 1
    messages.append(Message(id: id, text: text, outgoing: true, timestamp: .now, hasPhoto: photo))
    draft = ""
    position.scrollTo(edge: .bottom)
  }
}

private struct Bubble: TiledCellContent {
  let item: Message

  func body(context: CellContext<Bool>) -> some View {
    BubbleView(message: item, photoLoaded: context.state)
  }
}

private struct BubbleView: View {
  let message: Message
  let photoLoaded: CellStateStorage<Bool>
  @State private var hovering = false

  var body: some View {
    HStack(spacing: 10) {
      if message.outgoing { timestamp }
      VStack(alignment: .leading, spacing: 6) {
        if message.hasPhoto {
          if photoLoaded.value {
            Image("Lake")
              .resizable()
              .scaledToFit()
              .frame(maxWidth: 280)
              .clipShape(.rect(cornerRadius: 12))
          } else {
            ProgressView()
              .controlSize(.small)
              .padding(8)
              .task {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { photoLoaded.value = true }
              }
          }
        }
        if !message.text.isEmpty {
          Text(message.text)
            .textSelection(.enabled)
            .foregroundStyle(message.outgoing ? Color.white : .primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(message.outgoing ? Color.blue : Color.secondary.opacity(0.14), in: .rect(cornerRadius: 16))
        }
      }
      .frame(maxWidth: 360, alignment: message.outgoing ? .trailing : .leading)
      if !message.outgoing { timestamp }
    }
    .frame(maxWidth: .infinity, alignment: message.outgoing ? .trailing : .leading)
    .padding(.horizontal, 14)
    .padding(.vertical, 3)
    .contentShape(Rectangle())
    .onHover { hovering = $0 }
  }

  private var timestamp: some View {
    Text(message.timestamp, style: .time)
      .font(.caption)
      .foregroundStyle(.secondary)
      .fixedSize()
      .opacity(hovering ? 1 : 0)
  }
}
#endif
