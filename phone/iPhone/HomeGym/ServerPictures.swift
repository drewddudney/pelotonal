import UIKit
import RideCore

/// Everybody's picture on the gym's own server, where every machine and phone of the gym finds it. The household's iCloud,
/// which older phones and bikes still read, is kept in step beside it (`RiderPhotos`). The newest change wins at both ends:
/// a newer one at the server is loaded and goes on to iCloud, a newer one on this phone is sent, whether it was chosen
/// here, came from iCloud or is the first the server ever hears of. What can't be sent waits with its time.
///
/// A refusal is a sentence on the page. It never reaches the store, which takes a 401 or 403 as the end of the access.
@MainActor
final class ServerPictures: PictureServer {
    static let shared = ServerPictures()
    /// What the server says about a person after a change, for everything else that shows them (`HomeGymStore.take`).
    var heard: ((GymProfile, HomeGymClient) -> Void)?

    private var last: (account: GymMe, directory: HouseholdDirectory, client: HomeGymClient)?
    /// Counts the gyms, and the accesses to one, that this phone has had. What an earlier one answers late is not for this one.
    private var connection = 0
    /// People whose picture is on its way, in either direction.
    private var busy: Set<Rider> = []
    /// Chosen here a moment ago, by its time. The server's clock counts for these: the phone's may be wrong.
    private var fresh: [Rider: Date] = [:]
    /// Changes the server has said no to. Asking again would bring the same answer.
    private var refused: Set<String> = []
    private var photos: RiderPhotos { .shared }

    private init() { RiderPhotos.shared.server = self }

    /// After every answer about the people.
    func follow(_ account: GymMe, directory: HouseholdDirectory, client: HomeGymClient) {
        if let last, !client.isSame(as: last.client) { forget() }
        last = (account, directory, client)
        for person in account.profiles { if let rider = directory.rider(key: person.key) { look(at: rider) } }
    }

    /// The gym was disconnected. What was on its way waits, with its time, for the next connection. iCloud needn't.
    func forget() {
        connection += 1
        for rider in busy {
            if let change = photos.standing(rider), change.home == true {
                photos.waits(change, note: "Will sync when your gym is connected", for: rider)
            }
        }
        last = nil
        busy = []
        fresh = [:]
        refused = []
    }

    /// The app came back to the front, or the network did: what waits goes out.
    func retry() {
        for rider in last?.directory.riders ?? [] where photos.standing(rider)?.home == true { look(at: rider) }
    }

    // MARK: PictureServer

    func keeps(_ rider: Rider) -> Bool { person(rider)?.canEditLook == true }

    func changed(_ rider: Rider, here: Bool) {
        if here { fresh[rider] = photos.standing(rider)?.updatedAt }
        look(at: rider)
    }

    // MARK: Which way

    /// Nil also for a gym without this service.
    private func person(_ rider: Rider) -> GymProfile? {
        guard let last, last.account.people != nil, last.directory.rider(id: rider.id) != nil else { return nil }
        return last.account.profiles.first { $0.key == rider.profileKey }
    }

    private func look(at rider: Rider) {
        guard let client = last?.client, let person = person(rider), !busy.contains(rider) else { return }
        let here = photos.standing(rider), mayChange = person.canEditLook == true
        if let here, here.home == true, !mayChange {
            // The right went away while it waited.
            fresh[rider] = nil
            photos.putBack(here, note: Self.refusal(rider), for: rider)
            return look(at: rider)
        }
        let step = here != nil && fresh[rider] == here?.updatedAt ? .send
            : PersonPhoto.next(server: person.photo, phone: here.map { ($0.updatedAt, $0.removed) },
                               mayChange: mayChange && here.map { !$0.sample && !refused.contains(Self.name($0, rider)) } != false)
        switch step {
        case .nothing:
            // It had arrived, only the answer hadn't.
            if let here, here.home == true { photos.sent(here, as: person.photo, for: rider) }
        case .take: if let photo = person.photo { take(photo, for: rider, key: person.key, client: client) }
        case .send: send(rider, key: person.key, client: client)
        }
    }

    private func take(_ photo: PersonPhoto, for rider: Rider, key: String, client: HomeGymClient) {
        guard let etag = photo.etag else { return photos.take(nil, as: photo, for: rider) }
        if photos.standing(rider)?.etag == etag, let same = RiderPhotoStore.data(rider) { return photos.take(same, as: photo, for: rider) }
        busy.insert(rider)
        let asked = connection
        Task {
            // One that doesn't arrive is asked for with the next answer about the people.
            let jpeg = try? await client.photo(profile: key, etag: etag)
            guard asked == connection else { return }
            busy.remove(rider)
            if fresh[rider] != nil { return look(at: rider) }
            // A refresh while busy could not act on a removal or a different picture. Follow it now, even
            // if the first download failed. Only the current picture may reach the phone and iCloud.
            guard let latest = person(rider)?.photo else { return }
            guard latest.etag == etag else { return look(at: rider) }
            let here = photos.standing(rider).map { ($0.updatedAt, $0.removed) }
            if let jpeg, UIImage(data: jpeg) != nil, PersonPhoto.next(server: latest, phone: here, mayChange: false) == .take {
                photos.take(jpeg, as: latest, for: rider)
            }
        }
    }

    private func send(_ rider: Rider, key: String, client: HomeGymClient) {
        busy.insert(rider)
        let asked = connection
        Task {
            // An older phone or bike may have put a newer one into iCloud.
            if fresh[rider] == nil { await photos.sync() }
            guard asked == connection else { return }
            let result = await deliver(rider, key: key, client: client)
            guard asked == connection else { return }
            busy.remove(rider)
            switch result {
            case .said(let person): heard?(person, client)
            case .refused: look(at: rider)
            case .later: break
            }
            // Somebody chose another one while this one was on its way.
            if fresh[rider] != nil { look(at: rider) }
        }
    }

    private enum Delivery { case said(GymProfile), refused, later }

    /// Sends the picture as it is now.
    private func deliver(_ rider: Rider, key: String, client: HomeGymClient) async -> Delivery {
        guard let change = photos.standing(rider) else { return .later }
        let justNow = fresh.removeValue(forKey: rider) == change.updatedAt, made = change.home == true
        let jpeg = change.removed ? nil : RiderPhotoStore.data(rider).flatMap(PersonPicture.fitting)
        let asked = connection, answer: Result<GymProfile, Error>
        do {
            guard change.removed || jpeg != nil else { throw HomeGymError.server(status: 400, message: "") }
            answer = .success(try await client.savePhoto(profile: key, jpeg: jpeg, chosen: justNow ? nil : change.updatedAt))
        } catch { answer = .failure(error) }
        // Disconnected while it was on its way: whether it arrived is for the next connection to find out.
        guard asked == connection else { return .later }
        do {
            let person = try answer.get()
            photos.sent(change, as: person.photo, for: rider)
            // Another one chosen meanwhile may have moved behind the server's time for this one.
            if fresh[rider] != nil { fresh[rider] = photos.standing(rider)?.updatedAt }
            return .said(person)
        } catch HomeGymError.server(status: 409, _) {
            // Somebody was faster with a newer one. What the server says about the person now brings it.
            photos.sent(change, as: nil, for: rider)
            refused.insert(Self.name(change, rider))
            guard let person = try? await client.me().profiles.first(where: { $0.key == key }) else { return .later }
            return .said(person)
        } catch let error as HomeGymError where [400, 401, 403, 413].contains(error.status) {
            refused.insert(Self.name(change, rider))
            if made { photos.putBack(change, note: error.isDenied ? Self.refusal(rider) : "That picture didn’t work. Try another one.", for: rider) }
            return .refused
        } catch {
            // One that came from iCloud is looked at again with the next answer about the people anyway.
            let offline = error as? HomeGymError == .offline
            if made { photos.waits(change, note: offline ? "Will sync when you’re back online" : "Will sync when your gym answers", for: rider) }
            return .later
        }
    }

    private static func refusal(_ rider: Rider) -> String { "This account can’t change \(rider.name)’s picture." }
    private static func name(_ change: RiderPhotoStore.Entry, _ rider: Rider) -> String { "\(rider.id) \(PersonPhoto.milliseconds(change.updatedAt))" }
}
