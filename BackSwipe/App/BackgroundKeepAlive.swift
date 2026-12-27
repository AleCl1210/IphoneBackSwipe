import AVFoundation
import CoreLocation
import UIKit

/// Tiene BackSwipe attiva quando passa in secondo piano.
///
/// iOS sospende un'app appena l'utente apre un'altra app. Come StikDebug, qui
/// si usano due "background mode" (vedi Info.plist):
/// - audio: un suono silenzioso in loop (AVAudioEngine);
/// - location: aggiornamenti di posizione a bassa precisione (CLLocationManager).
/// Cosi il processo resta vivo (e il tunnel RSD con lui) mentre l'utente usa
/// altre app. iOS mostra l'indicatore blu della posizione.
final class BackgroundKeepAlive: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = BackgroundKeepAlive()

    @Published private(set) var isRunning = false
    @Published private(set) var status = "Non attiva"

    private let locationManager = CLLocationManager()
    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private var healthCheckTimer: Timer?
    private var wantsRunning = false
    private var audioRunning = false
    private var locationRunning = false

    private override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        locationManager.distanceFilter = CLLocationDistanceMax
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.showsBackgroundLocationIndicator = true
    }

    /// Avvia audio silenzioso e posizione. Va chiamato mentre l'app e in primo piano.
    func start() {
        wantsRunning = true
        startAudio()
        startLocation()
        startHealthCheck()
        isRunning = true
        updateStatus()
    }

    func stop() {
        wantsRunning = false
        healthCheckTimer?.invalidate()
        healthCheckTimer = nil
        audioRunning = false
        player.stop()
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        locationRunning = false
        locationManager.stopUpdatingLocation()
        isRunning = false
        status = "Non attiva"
    }

    // MARK: - Audio silenzioso

    private func startAudio() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: .mixWithOthers)
            try session.setActive(true)
            try startEngine()
            audioRunning = true
        } catch {
            audioRunning = false
            status = "Audio non disponibile: \(error.localizedDescription)"
        }
    }

    private func startEngine() throws {
        engine.stop()
        player.stop()
        engine = AVAudioEngine()
        player = AVAudioPlayerNode()
        engine.attach(player)
        let format = engine.mainMixerNode.outputFormat(forBus: 0)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        let frames = AVAudioFrameCount(format.sampleRate)
        if let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) {
            // Il buffer e gia a zero: e silenzio puro.
            buffer.frameLength = frames
            player.scheduleBuffer(buffer, at: nil, options: .loops)
        }
        try engine.start()
        player.play()
    }

    private func startHealthCheck() {
        healthCheckTimer?.invalidate()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            self?.recoverIfNeeded()
        }
        RunLoop.main.add(timer, forMode: .common)
        healthCheckTimer = timer
    }

    /// Se iOS interrompe l'audio (per esempio una telefonata o un video), riprova.
    private func recoverIfNeeded() {
        guard wantsRunning, audioRunning else { return }
        if !engine.isRunning || !player.isPlaying {
            try? AVAudioSession.sharedInstance().setActive(true)
            if !engine.isRunning {
                try? startEngine()
            } else {
                player.play()
            }
        }
    }

    // MARK: - Posizione

    private func startLocation() {
        switch locationManager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            locationRunning = true
            locationManager.startUpdatingLocation()
        case .notDetermined:
            locationManager.requestAlwaysAuthorization()
        case .denied, .restricted:
            locationRunning = false
        @unknown default:
            locationRunning = false
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            if wantsRunning {
                locationRunning = true
                manager.startUpdatingLocation()
            }
        case .denied, .restricted:
            locationRunning = false
        case .notDetermined:
            break
        @unknown default:
            locationRunning = false
        }
        updateStatus()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Va bene anche se la posizione non si trova (per esempio al chiuso):
        // conta solo che il servizio resti in funzione.
    }

    private func updateStatus() {
        guard wantsRunning else {
            status = "Non attiva"
            return
        }
        if locationRunning {
            status = "Attiva: audio silenzioso + posizione (indicatore blu)"
        } else {
            status = "Attiva solo con audio silenzioso (posizione non consentita)"
        }
    }
}
