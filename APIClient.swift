import Foundation

actor AssetEyeAPI {
    static let shared = AssetEyeAPI()

    func detectObjects(jpegData: Data) async throws -> [LiveDetection] {
        let url = AssetEyeConfig.backendURL.appendingPathComponent("/api/live-detect")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"

        let boundary = "Boundary-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"frame\"; filename=\"live.jpg\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(jpegData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(
                domain: "AssetEyeAPI",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: String(data: data, encoding: .utf8) ?? "Detection failed"]
            )
        }

        return try JSONDecoder().decode(LiveDetectionResponse.self, from: data).detections
    }
}
