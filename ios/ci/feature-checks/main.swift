import Foundation

func messageActionVisible(_ following: Bool) -> Bool {
    following && AppFeatureSnapshot.inboxEnabled
}

let defaults = UserDefaults.standard
let key = AppFeatureSnapshot.inboxCacheKey
defaults.removeObject(forKey: key)
defer { defaults.removeObject(forKey: key) }
assert(messageActionVisible(true))
defaults.set(false, forKey: key)
let group = DispatchGroup()
group.enter()
DispatchQueue.global().async {
    assert(!messageActionVisible(true))
    group.leave()
}
assert(group.wait(timeout: .now() + 5) == .success)
defaults.set(true, forKey: key)
assert(messageActionVisible(true))
assert(!messageActionVisible(false))
print("Feature snapshot: default, disabled, enabled and background/autoclosure reads passed")
