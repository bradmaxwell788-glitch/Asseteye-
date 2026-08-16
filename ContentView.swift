import SwiftUI

struct ContentView: View {
    @StateObject private var scanner = ScannerModel()
    @State private var showInventory = false
    @State private var exportURL: URL?

    var body: some View {
        ZStack {
            ARScannerContainer(model: scanner)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                header
                Spacer()

                if showInventory {
                    inventoryPanel
                } else {
                    scannerHUD
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(item: Binding(
            get: { exportURL.map { ExportItem(url: $0) } },
            set: { exportURL = $0?.url }
        )) { item in
            ShareSheet(items: [item.url])
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("AssetEye").font(.headline.bold())
                Text("Native AR prototype v0.7").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(scanner.trackingQuality).font(.caption.bold())
                Text(scanner.depthAvailable ? "LiDAR depth active" : "AR raycast fallback")
                    .font(.caption2)
                    .foregroundStyle(scanner.depthAvailable ? .green : .secondary)
            }
        }
        .padding()
        .background(.ultraThinMaterial)
    }

    private var scannerHUD: some View {
        VStack(spacing: 12) {
            HStack {
                metric("Objects", "\(scanner.trackedAssets.count)")
                metric("AI frames", "\(scanner.framesAnalysed)")
                metric("Status", scanner.scanning ? "SCANNING" : "PAUSED")
            }

            Text(scanner.status)
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Button(scanner.scanning ? "Pause Scan" : "Start Scan") {
                    scanner.scanning.toggle()
                }
                .buttonStyle(.borderedProminent)

                Button("Inventory") {
                    scanner.scanning = false
                    showInventory = true
                }
                .buttonStyle(.bordered)

                Button("Reset") {
                    scanner.scanning = false
                    scanner.reset()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding()
        .background(.ultraThinMaterial)
    }

    private var inventoryPanel: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Unique Inventory").font(.headline.bold())
                Spacer()
                Button("Back to Scan") { showInventory = false }
            }

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(scanner.inventory) { asset in
                        HStack {
                            Text("#\(asset.id)")
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(.green)

                            VStack(alignment: .leading) {
                                Text(asset.label).bold()
                                Text("\(asset.sightings) sightings • \(Int(asset.confidence * 100))%")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            VStack(alignment: .trailing) {
                                Text(String(format: "C %.2f, %.2f, %.2f", asset.centroidX, asset.centroidY, asset.centroidZ))
                                Text(String(format: "E %.2f × %.2f × %.2f m", asset.extentX, asset.extentY, asset.extentZ))
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            .frame(maxHeight: 330)

            HStack {
                Button("Export JSON") {
                    exportURL = try? InventoryExporter.makeJSON(scanner.inventory)
                }
                .buttonStyle(.borderedProminent)

                Button("Reset") {
                    scanner.reset()
                    showInventory = false
                }
                .buttonStyle(.bordered)
            }
        }
        .padding()
        .background(.ultraThinMaterial)
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.subheadline.bold())
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(8)
        .background(.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct ExportItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
