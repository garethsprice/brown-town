/// The lines the Alexa skill says at launch. Keep in step with lambda/index.js.
public enum LaunchPhrases {
    public static let all = [
        "All aboard the sleepy train to Brown Town.",
        "You've arrived in Brown Town. Population: you, and a million cozy frequencies.",
        "Welcome to Brown Town. Please keep your eyes closed and your worries at the door.",
        "Now entering Brown Town. Estimated time of awakening: who cares.",
        "Brown Town city limits. No thinking allowed beyond this point.",
        "The mayor of Brown Town has prepared your pillow. Sweet dreams.",
        "Gate 47 to Brown Town is now boarding. Final destination: sleep.",
        "You have reached Brown Town. The forecast tonight is a hundred percent brown and drowsy.",
        "Passport to Brown Town: approved. Consciousness: revoked.",
        "Welcome to Brown Town, the only town where doing nothing is the law.",
        "Arriving in Brown Town. Please stow your thoughts in the overhead compartment.",
        "Brown Town welcomes you. Shoes off. Brain off. Noise on.",
        "This is your captain speaking. We are beginning our descent into Brown Town.",
        "Another night, another trip to Brown Town. Let's get cozy.",
        "Rolling out the brown carpet just for you. Night night.",
        "Whoa there, old horse. Time to ride off into the brown sunset.",
        "Goodnight sleepy sweetie. The brown noise will take it from here.",
        "Even the sweetest kat needs rest. Welcome to Brown Town.",
        "Sweet kat, your bed in Brown Town has been freshly fluffed.",
    ]

    public static func random() -> String {
        all.randomElement()!
    }
}
