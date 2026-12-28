import SwiftUI
import Darwin
import MetricKit

// Two snapshots on demand. No sampling loop or CPU work while the screen is hidden.
private enum ProcessSample {
  static func footprint() -> Int64? {
    var info = task_vm_info_data_t()
    let count = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
    var size = mach_msg_type_number_t(count)
    let result = withUnsafeMutablePointer(to: &info) { ptr in
      ptr.withMemoryRebound(to: integer_t.self, capacity: count) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size)
      }
    }
    guard result == KERN_SUCCESS, info.phys_footprint > 0 else { return nil }
    return Int64(info.phys_footprint)
  }
  static func cpuSeconds() -> Double? {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
    return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
      + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
  }
  static func cpu() async -> String {
    let time = ProcessInfo.processInfo.systemUptime
    guard let start = cpuSeconds() else { return "Недоступно" }
    do { try await Task.sleep(for: .milliseconds(500)) } catch { return "Нет данных" }
    let duration = ProcessInfo.processInfo.systemUptime - time
    guard let end = cpuSeconds(), end >= start, duration > 0 else { return "Недоступно" }
    return String(format: "%.1f %%", 100 * (end - start) / duration)
  }
}

struct PerformanceView: View {
  @Bindable var model: Assistant
  @State private var refresh = 0
  @State private var ram = "Нет данных"
  @State private var cpu = "Нет данных"
  @State private var storage = "Нет данных"
  @State private var cache = "Нет данных"
  @State private var peak = "Нет данных"
  @Environment(\.scenePhase) private var phase

  private func bytes(_ value: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: value, countStyle: .memory)
  }
  private var readings: [(String,String)] {
    [
      ("Выбранный режим", model.performanceMode.title),
      ("Текущий режим", model.performance.mode.title),
      ("Нагрев", model.conditions.heat.rawValue),
      ("Энергосбережение iOS", model.conditions.lowPower ? "Вкл." : "Выкл."),
      ("Память приложения", ram),
      ("CPU приложения", cpu),
      ("Пик памяти MetricKit", peak),
      ("Запросы Groq в работе", String(model.activeRequests)),
      ("Микрофон Jarvis", model.inputActive ? "Активен" : "Выключен"),
      ("Аудиосессия Jarvis", model.sessionActive.map { $0 ? "Активна" : "Отключена" } ?? "Нет данных"),
      ("База SQLite", storage),
      ("Кэш геометрии", cache),
      ("Первый слышимый звук", "Недоступно")
    ]
  }
  private var report: String {
    let metrics = Latency.Metric.allCases.map {
      $0.rawValue + " — " + model.latency.last($0) + ", " + model.latency.summary($0)
    }
    return (["Jarvis 4.0"] + readings.map { $0.0 + " — " + $0.1 } + metrics)
      .joined(separator: "\n")
  }
  var body: some View {
    Form {
      Section("Производительность") {
        Picker("Режим", selection: $model.performanceMode) {
          ForEach(PerformanceMode.allCases, id: \.self) { mode in
            Text(mode.title).tag(mode)
          }
        }.pickerStyle(.inline)
        Toggle("Голосовое перебивание в экономичном режиме", isOn: $model.ecoInterruption)
        Text("Авто начинает с баланса. Пределы для круга — 12, 24 и 30 кадров/с. При нагреве, заряде ниже 20 % или энергосбережении нагрузка снижается. В экономичном режиме ответы краткие. Кнопка прерывания работает всегда.")
          .font(.footnote).foregroundStyle(.secondary)
      }
      Section("Замер на экране диагностики") {
        ForEach(readings, id: \.0) { item in
          LabeledContent(item.0, value: item.1)
        }
        Button("Обновить замер") { refresh += 1 }
        Text("CPU за полсекунды, 100 % соответствует одному ядру. Память по phys_footprint. Пик MetricKit за последний доступный период может относиться к другой сборке. Аудиостатус отражает состояние, известное Jarvis.")
          .font(.footnote).foregroundStyle(.secondary)
      }
      Section("Задержки за этот запуск") {
        ForEach(Latency.Metric.allCases, id: \.self) { metric in
          VStack(alignment: .leading, spacing: 4) {
            Text(metric.rawValue)
            Text(model.latency.last(metric)).monospacedDigit()
            Text(model.latency.summary(metric)).font(.footnote).foregroundStyle(.secondary)
          }
        }
        Text("Процентили по последним 100 замерам каждого типа, начиная с 20. Начало синтеза фиксируется по событию iOS. Задержка вывода на динамик или наушники неизвестна.")
          .font(.footnote).foregroundStyle(.secondary)
      }
      Section {
        Button("Очистить временный кэш") {
          model.purgeCaches()
          refresh += 1
        }
        Button("Сбросить замеры задержек") { model.latency = Latency() }
        ShareLink(item: report) { Label("Обезличенный отчёт", systemImage: "square.and.arrow.up") }
      }
    }
    .navigationTitle("Производительность и диагностика")
    .navigationBarTitleDisplayMode(.inline)
    .task(id: refresh) {
      guard phase == .active else { return }
      cache = bytes(Int64(OrbGeometry.cacheBytes))
      let total = await model.store.byteCount()
      storage = total == 0 ? "Нет базы или недоступна" : bytes(total)
      ram = ProcessSample.footprint().map(bytes) ?? "Недоступно"
      if let memory = MXMetricManager.shared.pastPayloads.last?.memoryMetrics {
        peak = bytes(Int64(memory.peakMemoryUsage.converted(to: .bytes).value))
      }
      let result = await ProcessSample.cpu()
      if !Task.isCancelled && phase == .active { cpu = result }
    }
    .onChange(of: phase) { _, _ in refresh += 1 }
  }
}
