import Foundation

enum ExerciseEquipment: String, CaseIterable, Identifiable {
    case barbell, ezBar, dumbbell, kettlebell, cable, machine, smithMachine, resistanceBand
    case bodyweight, pullUpBar, dipBars, abWheel, treadmill, bike, rower, elliptical, stairClimber, jumpRope

    var id: Self { self }

    var displayName: String {
        switch self {
        case .barbell: return "Barbell"
        case .ezBar: return "EZ bar"
        case .dumbbell: return "Dumbbells"
        case .kettlebell: return "Kettlebell"
        case .cable: return "Cable"
        case .machine: return "Strength machine"
        case .smithMachine: return "Smith machine"
        case .resistanceBand: return "Resistance band"
        case .bodyweight: return "Bodyweight"
        case .pullUpBar: return "Pull-up bar"
        case .dipBars: return "Dip bars"
        case .abWheel: return "Ab wheel"
        case .treadmill: return "Treadmill"
        case .bike: return "Stationary bike"
        case .rower: return "Rowing machine"
        case .elliptical: return "Elliptical"
        case .stairClimber: return "Stair climber"
        case .jumpRope: return "Jump rope"
        }
    }
}

enum MovementPattern: String {
    case horizontalPress, verticalPress, chestFly, horizontalPull, verticalPull, shoulderExtension
    case lateralRaise, frontRaise, rearDeltFly, shrug, elbowFlexion, elbowExtension, wristFlexion, wristExtension
    case squat, lunge, hipHinge, hipExtension, kneeFlexion, kneeExtension, hipAbduction, hipAdduction, calfRaise
    case trunkFlexion, legRaise, rotation, antiRotation, plank, sidePlank, rollout, cardio

    var displayName: String {
        switch self {
        case .horizontalPress: return "Horizontal press"
        case .verticalPress: return "Vertical press"
        case .chestFly: return "Chest fly"
        case .horizontalPull: return "Horizontal pull"
        case .verticalPull: return "Vertical pull"
        case .shoulderExtension: return "Shoulder extension"
        case .lateralRaise: return "Lateral raise"
        case .frontRaise: return "Front raise"
        case .rearDeltFly: return "Rear delt fly"
        case .shrug: return "Shrug"
        case .elbowFlexion: return "Elbow flexion"
        case .elbowExtension: return "Elbow extension"
        case .wristFlexion: return "Wrist flexion"
        case .wristExtension: return "Wrist extension"
        case .squat: return "Squat"
        case .lunge: return "Lunge"
        case .hipHinge: return "Hip hinge"
        case .hipExtension: return "Hip extension"
        case .kneeFlexion: return "Knee flexion"
        case .kneeExtension: return "Knee extension"
        case .hipAbduction: return "Hip abduction"
        case .hipAdduction: return "Hip adduction"
        case .calfRaise: return "Calf raise"
        case .trunkFlexion: return "Trunk flexion"
        case .legRaise: return "Leg raise"
        case .rotation: return "Trunk rotation"
        case .antiRotation: return "Anti-rotation"
        case .plank: return "Plank"
        case .sidePlank: return "Side plank"
        case .rollout: return "Rollout"
        case .cardio: return "Cardio"
        }
    }

    var isCompound: Bool {
        switch self {
        case .horizontalPress, .verticalPress, .horizontalPull, .verticalPull, .squat, .lunge, .hipHinge, .hipExtension:
            return true
        default: return false
        }
    }
}

enum ExerciseLibrary {
    struct Entry: Identifiable, Equatable {
        let id: String
        let name: String
        let primaryMuscle: MuscleGroup
        let secondaryMuscles: [MuscleGroup]
        let equipment: ExerciseEquipment
        let pattern: MovementPattern
        let trackingMode: TrackingMode
        let stretchBiased: Bool
        let aliases: [String]
        let cues: [String]

        init(_ id: String, _ name: String, _ primary: MuscleGroup, _ secondary: [MuscleGroup],
             _ equipment: ExerciseEquipment, _ pattern: MovementPattern, mode: TrackingMode = .weightReps,
             stretchBiased: Bool = false, aliases: [String] = [], cues: [String]) {
            self.id = id
            self.name = name
            primaryMuscle = primary
            secondaryMuscles = secondary
            self.equipment = equipment
            self.pattern = pattern
            trackingMode = mode
            self.stretchBiased = stretchBiased
            self.aliases = aliases
            self.cues = cues
        }
    }

    private static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    private static let searchableEntries = entries.sorted { $0.name < $1.name }.map { entry in
        let terms = [entry.name, entry.equipment.displayName, entry.pattern.displayName, entry.primaryMuscle.displayName]
            + entry.secondaryMuscles.map(\.displayName) + entry.aliases
        return (entry, normalized(terms.joined(separator: " ")))
    }
    private static let nameMatches = Dictionary(grouping: entries.flatMap { entry in
        ([entry.name] + entry.aliases).map { (normalized($0), entry) }
    }, by: \.0)

    static func entry(id: String?) -> Entry? { id.flatMap { byID[$0] } }

    static func match(name: String, mode: TrackingMode) -> Entry? {
        guard let matches = nameMatches[normalized(name)] else { return nil }
        let compatible = matches.map(\.1).filter { $0.trackingMode == mode }
        guard let entry = compatible.first, compatible.allSatisfy({ $0.id == entry.id }) else { return nil }
        return entry
    }

    static func search(_ query: String) -> [Entry] {
        let words = normalized(query).split(separator: " ")
        return searchableEntries.compactMap { entry, terms in
            words.allSatisfy { terms.contains($0) } ? entry : nil
        }
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    static let entries: [Entry] = [
        // Chest
        .init("barbell-bench-press", "Barbell Bench Press", .chest, [.triceps, .frontDelts], .barbell, .horizontalPress,
              aliases: ["Bench Press", "Flat Bench Press", "Flat Barbell Bench Press"],
              cues: ["Set your shoulder blades against the bench.", "Touch the bar low on your chest."]),
        .init("incline-barbell-press", "Incline Barbell Press", .chest, [.frontDelts, .triceps], .barbell, .horizontalPress,
              aliases: ["Incline Bench Press"], cues: ["Set a low incline.", "Lower toward your upper chest."]),
        .init("dumbbell-bench-press", "Dumbbell Bench Press", .chest, [.triceps, .frontDelts], .dumbbell, .horizontalPress,
              aliases: ["Flat Dumbbell Press", "DB Bench Press"], cues: ["Keep your wrists above your elbows.", "Lower both bells evenly."]),
        .init("incline-dumbbell-press", "Incline Dumbbell Press", .chest, [.frontDelts, .triceps], .dumbbell, .horizontalPress,
              aliases: ["Incline DB Press"], cues: ["Use a shallow incline.", "Keep your forearms upright at the bottom."]),
        .init("machine-chest-press", "Machine Chest Press", .chest, [.triceps, .frontDelts], .machine, .horizontalPress,
              aliases: ["Chest Press"], cues: ["Set the handles at mid-chest height.", "Keep your back against the pad."]),
        .init("smith-bench-press", "Smith Machine Bench Press", .chest, [.triceps, .frontDelts], .smithMachine, .horizontalPress,
              aliases: ["Smith Bench Press"], cues: ["Line up the bench so the bar meets mid-chest.", "Set the safety stops."]),
        .init("push-up", "Push-Up", .chest, [.triceps, .frontDelts], .bodyweight, .horizontalPress, mode: .bodyweightReps,
              aliases: ["Push-ups", "Pushups"], cues: ["Keep your hips and shoulders in one line.", "Lower your chest between your hands."]),
        .init("chest-dip", "Chest Dip", .chest, [.triceps, .frontDelts], .dipBars, .horizontalPress, mode: .bodyweightReps,
              cues: ["Lean your torso slightly forward.", "Lower only as far as your shoulders stay comfortable."]),
        .init("pec-deck-fly", "Pec Deck Fly", .chest, [.frontDelts], .machine, .chestFly, stretchBiased: true,
              aliases: ["Pec Deck", "Machine Fly"], cues: ["Set the handles near chest height.", "Bring your upper arms together without shrugging."]),
        .init("cable-fly", "Cable Chest Fly", .chest, [.frontDelts], .cable, .chestFly, stretchBiased: true,
              aliases: ["Cable Fly", "Cable Crossover"], cues: ["Keep a slight bend in your elbows.", "Return slowly until your chest stretches."]),
        .init("dumbbell-fly", "Dumbbell Fly", .chest, [.frontDelts], .dumbbell, .chestFly, stretchBiased: true,
              aliases: ["DB Fly"], cues: ["Hold a soft elbow bend throughout.", "Stop the descent before your shoulders roll forward."]),

        // Back
        .init("lat-pulldown", "Lat Pulldown", .lats, [.biceps, .rearDelts], .cable, .verticalPull,
              aliases: ["Lat Pull Down"], cues: ["Drive your elbows down.", "Let your arms extend under control."]),
        .init("neutral-grip-pulldown", "Neutral-Grip Pulldown", .lats, [.biceps, .upperBack], .cable, .verticalPull,
              aliases: ["Close Grip Lat Pulldown"], cues: ["Use a palms-facing handle.", "Pull toward your upper chest without leaning farther back."]),
        .init("plate-loaded-pulldown", "Plate-Loaded Pulldown", .lats, [.biceps, .upperBack], .machine, .verticalPull,
              cues: ["Secure your thighs under the pad.", "Bring your elbows toward your sides."]),
        .init("pull-up", "Pull-Up", .lats, [.biceps, .upperBack], .pullUpBar, .verticalPull, mode: .bodyweightReps,
              aliases: ["Pull-ups", "Pullups"], cues: ["Start from a controlled hang.", "Pull your elbows toward your ribs."]),
        .init("chin-up", "Chin-Up", .lats, [.biceps, .upperBack], .pullUpBar, .verticalPull, mode: .bodyweightReps,
              aliases: ["Chin-ups", "Chinups"], cues: ["Face your palms toward you.", "Lower to straight arms without swinging."]),
        .init("straight-arm-pulldown", "Straight-Arm Pulldown", .lats, [.triceps], .cable, .shoulderExtension,
              aliases: ["Cable Pullover"], cues: ["Keep your elbows slightly bent and still.", "Sweep the handle toward your thighs."]),
        .init("dumbbell-pullover", "Dumbbell Pullover", .lats, [.chest, .triceps], .dumbbell, .shoulderExtension,
              stretchBiased: true, cues: ["Keep your ribs down as the bell moves overhead.", "Hold the same elbow angle throughout."]),
        .init("seated-cable-row", "Seated Cable Row", .upperBack, [.lats, .biceps, .rearDelts], .cable, .horizontalPull,
              aliases: ["Cable Row"], cues: ["Keep your torso still.", "Pull the handle toward your lower ribs."]),
        .init("barbell-row", "Barbell Row", .upperBack, [.lats, .biceps, .lowerBack], .barbell, .horizontalPull,
              aliases: ["Bent-Over Row", "Bent-Over Barbell Row"], cues: ["Hinge and hold your torso angle.", "Row toward your lower ribs."]),
        .init("chest-supported-dumbbell-row", "Chest-Supported Dumbbell Row", .upperBack, [.lats, .biceps, .rearDelts],
              .dumbbell, .horizontalPull, cues: ["Keep your chest against the incline bench.", "Drive your elbows back without shrugging."]),
        .init("machine-row", "Chest-Supported Machine Row", .upperBack, [.lats, .biceps, .rearDelts], .machine, .horizontalPull,
              aliases: ["Machine Row", "Chest-Supported T-Bar Row"], cues: ["Adjust the pad so you can reach forward.", "Pull back without lifting your chest."]),
        .init("one-arm-dumbbell-row", "One-Arm Dumbbell Row", .lats, [.upperBack, .biceps], .dumbbell, .horizontalPull,
              aliases: ["One Arm DB Row", "Single-Arm Dumbbell Row"], cues: ["Keep your shoulders square.", "Pull your elbow toward your back pocket."]),
        .init("one-arm-cable-row", "One-Arm Cable Row", .lats, [.upperBack, .biceps], .cable, .horizontalPull,
              cues: ["Brace your torso against rotation.", "Pull your elbow toward your hip."]),
        .init("inverted-row", "Inverted Row", .upperBack, [.lats, .biceps, .rearDelts], .smithMachine, .horizontalPull,
              mode: .bodyweightReps, aliases: ["Bodyweight Row"],
              cues: ["Hold your body in a straight line.", "Pull your chest toward the bar."]),

        // Shoulders and traps
        .init("barbell-overhead-press", "Barbell Overhead Press", .frontDelts, [.sideDelts, .triceps], .barbell, .verticalPress,
              aliases: ["Overhead Press", "OHP", "Military Press"], cues: ["Brace your abs and glutes.", "Press the bar close to your face."]),
        .init("dumbbell-overhead-press", "Dumbbell Overhead Press", .frontDelts, [.sideDelts, .triceps], .dumbbell, .verticalPress,
              aliases: ["Overhead Dumbbell Press", "Dumbbell Shoulder Press", "DB Shoulder Press"],
              cues: ["Keep your forearms vertical.", "Finish with the bells over your shoulders."]),
        .init("machine-shoulder-press", "Machine Shoulder Press", .frontDelts, [.sideDelts, .triceps], .machine, .verticalPress,
              aliases: ["Shoulder Press Machine"], cues: ["Set the seat so the handles start near your shoulders.", "Keep your ribs down as you press."]),
        .init("arnold-press", "Arnold Press", .frontDelts, [.sideDelts, .triceps], .dumbbell, .verticalPress,
              cues: ["Start with your palms facing you.", "Rotate smoothly as you press overhead."]),
        .init("dumbbell-lateral-raise", "Dumbbell Lateral Raise", .sideDelts, [.traps], .dumbbell, .lateralRaise,
              aliases: ["Lateral Raise", "Lateral Raises"], cues: ["Lead with your elbows slightly forward.", "Lower slowly without swinging."]),
        .init("cable-lateral-raise", "Cable Lateral Raise", .sideDelts, [.traps], .cable, .lateralRaise, stretchBiased: true,
              cues: ["Set the pulley low and stand side-on.", "Keep your torso still as your arm rises."]),
        .init("machine-lateral-raise", "Machine Lateral Raise", .sideDelts, [.traps], .machine, .lateralRaise,
              cues: ["Align your shoulders with the machine pivots.", "Lift the pads with your elbows."]),
        .init("dumbbell-front-raise", "Dumbbell Front Raise", .frontDelts, [.chest], .dumbbell, .frontRaise,
              aliases: ["Front Raise", "Front Raises"], cues: ["Start with your ribs stacked over your hips.", "Raise to shoulder height without leaning back."]),
        .init("cable-front-raise", "Cable Front Raise", .frontDelts, [.chest], .cable, .frontRaise,
              cues: ["Use a low pulley.", "Lift with a soft elbow while keeping your torso still."]),
        .init("dumbbell-rear-delt-fly", "Dumbbell Rear Delt Fly", .rearDelts, [.upperBack], .dumbbell, .rearDeltFly,
              stretchBiased: true, aliases: ["Rear Delt Fly", "Reverse Dumbbell Fly"],
              cues: ["Hinge at the hips or brace on a bench.", "Sweep your upper arms out without shrugging."]),
        .init("reverse-pec-deck", "Reverse Pec Deck", .rearDelts, [.upperBack], .machine, .rearDeltFly, stretchBiased: true,
              aliases: ["Machine Rear Delt Fly"], cues: ["Set the handles at shoulder height.", "Keep your chest against the pad."]),
        .init("cable-rear-delt-fly", "Cable Rear Delt Fly", .rearDelts, [.upperBack], .cable, .rearDeltFly, stretchBiased: true,
              cues: ["Cross your hands in front to start.", "Sweep the cables apart with fixed elbow angles."]),
        .init("face-pull", "Cable Face Pull", .rearDelts, [.upperBack, .traps], .cable, .rearDeltFly,
              aliases: ["Face Pull"], cues: ["Set the pulley near eye level.", "Pull the rope ends beside your face."]),
        .init("dumbbell-shrug", "Dumbbell Shrug", .traps, [.forearms], .dumbbell, .shrug,
              aliases: ["Shrug", "Shrugs"], cues: ["Let your arms hang straight.", "Lift your shoulders straight up and pause."]),
        .init("barbell-shrug", "Barbell Shrug", .traps, [.forearms], .barbell, .shrug,
              cues: ["Keep the bar close to your thighs.", "Lift your shoulders without rolling them."]),
        .init("cable-shrug", "Cable Shrug", .traps, [.forearms], .cable, .shrug,
              cues: ["Set the pulley low.", "Lift your shoulders while keeping your elbows straight."]),

        // Arms
        .init("barbell-curl", "Barbell Curl", .biceps, [.forearms], .barbell, .elbowFlexion,
              aliases: ["Barbell Bicep Curl"], cues: ["Keep your elbows close to your sides.", "Lower without swinging your torso."]),
        .init("ez-bar-curl", "EZ-Bar Curl", .biceps, [.forearms], .ezBar, .elbowFlexion,
              cues: ["Grip the angled sections comfortably.", "Curl while keeping your upper arms still."]),
        .init("dumbbell-curl", "Dumbbell Curl", .biceps, [.forearms], .dumbbell, .elbowFlexion,
              aliases: ["Bicep Curl", "DB Curl"], cues: ["Turn your palms up as you curl.", "Keep your upper arms still."]),
        .init("hammer-curl", "Dumbbell Hammer Curl", .biceps, [.forearms], .dumbbell, .elbowFlexion,
              aliases: ["Hammer Curl", "Hammer Curls"], cues: ["Keep your palms facing each other.", "Straighten your elbows under control."]),
        .init("cable-curl", "Cable Biceps Curl", .biceps, [.forearms], .cable, .elbowFlexion,
              aliases: ["Cable Bicep Curl", "Cable Curl"], cues: ["Set the pulley low.", "Keep your elbows by your sides through the curl."]),
        .init("preacher-curl", "Preacher Curl", .biceps, [.forearms], .ezBar, .elbowFlexion, stretchBiased: true,
              aliases: ["EZ-Bar Preacher Curl"], cues: ["Plant your upper arms against the pad.", "Use a slow descent near full extension."]),
        .init("machine-preacher-curl", "Machine Preacher Curl", .biceps, [.forearms], .machine, .elbowFlexion, stretchBiased: true,
              cues: ["Align your elbows with the machine pivot.", "Keep your upper arms on the pad."]),
        .init("incline-dumbbell-curl", "Incline Dumbbell Curl", .biceps, [.forearms], .dumbbell, .elbowFlexion, stretchBiased: true,
              aliases: ["Incline Curl"], cues: ["Let your arms hang behind your torso.", "Keep your shoulders against the bench."]),
        .init("bayesian-curl", "Bayesian Cable Curl", .biceps, [.forearms], .cable, .elbowFlexion, stretchBiased: true,
              aliases: ["Behind-the-Body Cable Curl"], cues: ["Face away from a low pulley.", "Keep your upper arm just behind your side."]),
        .init("reverse-curl", "Reverse Curl", .forearms, [.biceps], .barbell, .elbowFlexion,
              cues: ["Use an overhand grip.", "Keep your wrists straight as your elbows bend."]),
        .init("cable-pushdown", "Cable Triceps Pushdown", .triceps, [.forearms], .cable, .elbowExtension,
              aliases: ["Cable Tricep Pushdown", "Triceps Pressdown", "Rope Pushdown"],
              cues: ["Pin your elbows near your sides.", "Straighten your arms without leaning into the handle."]),
        .init("dumbbell-overhead-extension", "Dumbbell Overhead Triceps Extension", .triceps, [.forearms], .dumbbell, .elbowExtension,
              stretchBiased: true, aliases: ["Two-Arm Dumbbell Extension", "Overhead Dumbbell Extension"],
              cues: ["Point your upper arms up.", "Lower the bell behind your head without arching your back."]),
        .init("cable-overhead-extension", "Cable Overhead Triceps Extension", .triceps, [.forearms], .cable, .elbowExtension,
              stretchBiased: true, cues: ["Brace in a staggered stance.", "Let your elbows bend while keeping your upper arms steady."]),
        .init("skull-crusher", "EZ-Bar Skull Crusher", .triceps, [.forearms], .ezBar, .elbowExtension, stretchBiased: true,
              aliases: ["Skull Crushers", "Lying Triceps Extension"], cues: ["Angle your upper arms slightly back.", "Lower the bar behind the crown of your head."]),
        .init("dumbbell-kickback", "Dumbbell Triceps Kickback", .triceps, [], .dumbbell, .elbowExtension,
              aliases: ["Tricep Kickback"], cues: ["Bring your upper arm in line with your torso.", "Straighten only at the elbow."]),
        .init("close-grip-bench-press", "Close-Grip Bench Press", .triceps, [.chest, .frontDelts], .barbell, .horizontalPress,
              cues: ["Grip about shoulder width.", "Keep your elbows near your sides on the descent."]),
        .init("bench-dip", "Bench Dip", .triceps, [.chest, .frontDelts], .bodyweight, .horizontalPress, mode: .bodyweightReps,
              aliases: ["Bench Dips"], cues: ["Keep your hips close to the bench.", "Use a depth your shoulders tolerate."]),
        .init("triceps-dip", "Parallel Bar Triceps Dip", .triceps, [.chest, .frontDelts], .dipBars, .horizontalPress, mode: .bodyweightReps,
              aliases: ["Triceps Dip"], cues: ["Keep your torso upright.", "Drive your elbows back and then straighten them."]),
        .init("dumbbell-wrist-curl", "Dumbbell Wrist Curl", .forearms, [], .dumbbell, .wristFlexion,
              aliases: ["Wrist Curl"], cues: ["Rest your forearms on your thighs, palms up.", "Move only your wrists."]),
        .init("reverse-wrist-curl", "Reverse Wrist Curl", .forearms, [], .dumbbell, .wristExtension,
              cues: ["Support your forearms with your palms down.", "Lift the backs of your hands slowly."]),

        // Lower body
        .init("barbell-back-squat", "Barbell Back Squat", .quads, [.glutes, .hamstrings, .lowerBack], .barbell, .squat,
              stretchBiased: true, aliases: ["Back Squat", "Barbell Squat", "Weighted Squat"],
              cues: ["Brace before bending your hips and knees.", "Keep pressure across the whole foot."]),
        .init("barbell-front-squat", "Barbell Front Squat", .quads, [.glutes, .upperBack], .barbell, .squat, stretchBiased: true,
              aliases: ["Front Squat"], cues: ["Keep your elbows high.", "Let your knees travel over your toes."]),
        .init("goblet-squat", "Dumbbell Goblet Squat", .quads, [.glutes, .adductors], .dumbbell, .squat, stretchBiased: true,
              aliases: ["Goblet Squat"], cues: ["Hold the bell close to your chest.", "Sit between your hips with heels down."]),
        .init("kettlebell-goblet-squat", "Kettlebell Goblet Squat", .quads, [.glutes, .adductors], .kettlebell, .squat, stretchBiased: true,
              cues: ["Hold the horns at chest height.", "Keep your knees tracking with your toes."]),
        .init("smith-squat", "Smith Machine Squat", .quads, [.glutes, .adductors], .smithMachine, .squat, stretchBiased: true,
              cues: ["Find a foot position that stays flat under the bar path.", "Set the safeties before starting."]),
        .init("bodyweight-squat", "Bodyweight Squat", .quads, [.glutes], .bodyweight, .squat, mode: .bodyweightReps,
              stretchBiased: true, aliases: ["Free Squat", "Air Squat"], cues: ["Keep your heels down.", "Let your knees follow your toes."]),
        .init("hack-squat", "Hack Squat", .quads, [.glutes, .adductors], .machine, .squat, stretchBiased: true,
              cues: ["Keep your hips against the pad.", "Choose a stance that lets your knees bend comfortably."]),
        .init("leg-press", "Leg Press", .quads, [.glutes, .hamstrings], .machine, .squat, stretchBiased: true,
              aliases: ["45 Degree Leg Press"], cues: ["Keep your lower back on the pad.", "Lower only as far as you can keep your pelvis still."]),
        .init("dumbbell-split-squat", "Dumbbell Split Squat", .quads, [.glutes, .adductors], .dumbbell, .lunge, stretchBiased: true,
              cues: ["Keep most of your pressure on the front foot.", "Lower your back knee toward the floor."]),
        .init("bulgarian-split-squat", "Dumbbell Bulgarian Split Squat", .quads, [.glutes, .adductors], .dumbbell, .lunge,
              stretchBiased: true, aliases: ["Bulgarian Split Squat"],
              cues: ["Rest the rear foot on a low bench.", "Keep your front knee aligned with your foot."]),
        .init("barbell-reverse-lunge", "Barbell Reverse Lunge", .quads, [.glutes, .adductors], .barbell, .lunge,
              cues: ["Step back while keeping your front foot planted.", "Drive through the front foot to stand."]),
        .init("reverse-lunge", "Bodyweight Reverse Lunge", .quads, [.glutes, .adductors], .bodyweight, .lunge, mode: .bodyweightReps,
              aliases: ["Reverse Lunge"], cues: ["Step straight back.", "Keep your chest stacked over the front leg."]),
        .init("leg-extension", "Leg Extension", .quads, [], .machine, .kneeExtension,
              cues: ["Line up your knee with the machine pivot.", "Extend smoothly and pause near the top."]),
        .init("reverse-nordic", "Reverse Nordic Curl", .quads, [], .bodyweight, .kneeExtension, mode: .bodyweightReps,
              stretchBiased: true, cues: ["Keep a straight line from knees to shoulders.", "Lean back from the knees within your control."]),
        .init("barbell-rdl", "Barbell Romanian Deadlift", .hamstrings, [.glutes, .lowerBack], .barbell, .hipHinge,
              stretchBiased: true, aliases: ["Romanian Deadlift", "RDL", "Barbell RDL"],
              cues: ["Push your hips back with a soft knee bend.", "Keep the bar close to your legs."]),
        .init("dumbbell-rdl", "Dumbbell Romanian Deadlift", .hamstrings, [.glutes, .lowerBack], .dumbbell, .hipHinge,
              stretchBiased: true, aliases: ["Dumbbell RDL", "DB RDL"],
              cues: ["Slide the bells down close to your legs.", "Stop where you can still hold a braced back."]),
        .init("good-morning", "Barbell Good Morning", .hamstrings, [.glutes, .lowerBack], .barbell, .hipHinge,
              stretchBiased: true, aliases: ["Good Morning"], cues: ["Brace with a slight bend in your knees.", "Send your hips back to hinge."]),
        .init("barbell-deadlift", "Conventional Deadlift", .glutes, [.hamstrings, .lowerBack, .quads], .barbell, .hipHinge,
              aliases: ["Deadlift", "Barbell Deadlift"], cues: ["Start with the bar over midfoot.", "Push the floor away and keep the bar close."]),
        .init("trap-bar-deadlift", "Trap Bar Deadlift", .glutes, [.quads, .hamstrings, .traps], .barbell, .hipHinge,
              aliases: ["Hex Bar Deadlift"], cues: ["Stand centered in the frame.", "Drive through the floor without leaning back at the top."]),
        .init("kettlebell-deadlift", "Kettlebell Deadlift", .glutes, [.hamstrings, .lowerBack], .kettlebell, .hipHinge,
              cues: ["Start with the bell between your feet.", "Hinge back and stand tall with the bell close."]),
        .init("seated-leg-curl", "Seated Leg Curl", .hamstrings, [.calves], .machine, .kneeFlexion,
              stretchBiased: true, aliases: ["Leg Curl", "Machine Leg Curl"],
              cues: ["Align your knees with the machine pivot.", "Keep your hips pinned as you curl."]),
        .init("lying-leg-curl", "Lying Leg Curl", .hamstrings, [.calves], .machine, .kneeFlexion,
              aliases: ["Prone Leg Curl"], cues: ["Keep your hips on the pad.", "Curl without lifting your lower back."]),
        .init("nordic-curl", "Nordic Hamstring Curl", .hamstrings, [.calves, .glutes], .bodyweight, .kneeFlexion,
              mode: .bodyweightReps, stretchBiased: true, aliases: ["Nordic Curl"],
              cues: ["Secure your ankles before you start.", "Lower from your knees with your hips extended."]),
        .init("band-leg-curl", "Band Leg Curl", .hamstrings, [.calves], .resistanceBand, .kneeFlexion, mode: .bodyweightReps,
              cues: ["Anchor the band low.", "Keep your thighs still while bending your knees."]),
        .init("barbell-hip-thrust", "Barbell Hip Thrust", .glutes, [.hamstrings], .barbell, .hipExtension,
              aliases: ["Hip Thrust"], cues: ["Brace your upper back against the bench.", "Finish by squeezing your glutes with ribs down."]),
        .init("machine-hip-thrust", "Machine Hip Thrust", .glutes, [.hamstrings], .machine, .hipExtension,
              cues: ["Set the belt or pad over your hip crease.", "Drive up through your whole foot."]),
        .init("dumbbell-glute-bridge", "Dumbbell Glute Bridge", .glutes, [.hamstrings], .dumbbell, .hipExtension,
              cues: ["Hold the bell across your hips.", "Raise your hips without arching your lower back."]),
        .init("hip-abduction-machine", "Machine Hip Abduction", .abductors, [.glutes], .machine, .hipAbduction,
              aliases: ["Hip Abduction"], cues: ["Stay seated against the pad.", "Move your knees apart and return slowly."]),
        .init("cable-hip-abduction", "Cable Hip Abduction", .abductors, [.glutes], .cable, .hipAbduction,
              cues: ["Use a low ankle cuff and hold the tower for balance.", "Move your leg out without tipping your pelvis."]),
        .init("band-lateral-walk", "Band Lateral Walk", .abductors, [.glutes], .resistanceBand, .hipAbduction, mode: .bodyweightReps,
              cues: ["Keep light tension on the band between steps.", "Point your toes forward."]),
        .init("hip-adduction-machine", "Machine Hip Adduction", .adductors, [], .machine, .hipAdduction, stretchBiased: true,
              aliases: ["Hip Adduction"], cues: ["Start from a comfortable open position.", "Bring the pads together without shifting your hips."]),
        .init("cable-hip-adduction", "Cable Hip Adduction", .adductors, [], .cable, .hipAdduction,
              cues: ["Brace with your free hand on the tower.", "Cross your working leg in front of the standing leg."]),
        .init("standing-calf-raise", "Standing Machine Calf Raise", .calves, [], .machine, .calfRaise, stretchBiased: true,
              aliases: ["Calf Raises", "Standing Calf Raise"], cues: ["Lower your heels slowly.", "Rise onto the balls of both feet."]),
        .init("seated-calf-raise", "Seated Calf Raise", .calves, [], .machine, .calfRaise, stretchBiased: true,
              cues: ["Place the pad just above your knees.", "Move through your ankles without bouncing."]),
        .init("dumbbell-calf-raise", "Dumbbell Calf Raise", .calves, [], .dumbbell, .calfRaise, stretchBiased: true,
              cues: ["Use one hand for balance if needed.", "Pause at the top before lowering."]),
        .init("bodyweight-calf-raise", "Bodyweight Calf Raise", .calves, [], .bodyweight, .calfRaise, mode: .bodyweightReps,
              cues: ["Keep pressure across the ball of each foot.", "Lower under control before the next rep."]),

        // Core
        .init("crunch", "Crunch", .abs, [], .bodyweight, .trunkFlexion, mode: .bodyweightReps,
              aliases: ["Crunches"], cues: ["Curl your ribs toward your hips.", "Keep your neck relaxed."]),
        .init("cable-crunch", "Cable Crunch", .abs, [], .cable, .trunkFlexion,
              cues: ["Keep your hips mostly still.", "Exhale as you curl your ribs toward your pelvis."]),
        .init("machine-crunch", "Machine Crunch", .abs, [], .machine, .trunkFlexion,
              cues: ["Adjust the pad so you can curl through your trunk.", "Return slowly without letting the stack settle."]),
        .init("lying-leg-raise", "Lying Leg Raise", .abs, [], .bodyweight, .legRaise, mode: .bodyweightReps,
              aliases: ["Leg Raises", "Leg Raise"], cues: ["Press your lower back toward the floor.", "Lower your legs only as far as you can stay braced."]),
        .init("hanging-knee-raise", "Hanging Knee Raise", .abs, [], .pullUpBar, .legRaise, mode: .bodyweightReps,
              cues: ["Start from a still hang.", "Curl your pelvis up as your knees rise."]),
        .init("plank", "Plank", .abs, [.obliques], .bodyweight, .plank, mode: .duration,
              cues: ["Stack your elbows under your shoulders.", "Squeeze your glutes and keep breathing."]),
        .init("long-lever-plank", "Long-Lever Plank", .abs, [.obliques], .bodyweight, .plank, mode: .duration,
              cues: ["Place your elbows a little ahead of your shoulders.", "Keep your ribs down and hips level."]),
        .init("side-plank", "Side Plank", .obliques, [.abs, .abductors], .bodyweight, .sidePlank, mode: .duration,
              cues: ["Stack your shoulder over your elbow.", "Lift your hips and keep your torso facing forward."]),
        .init("bent-knee-side-plank", "Bent-Knee Side Plank", .obliques, [.abs, .abductors], .bodyweight, .sidePlank, mode: .duration,
              cues: ["Bend your knees and stack them together.", "Lift your hips in line with your shoulders."]),
        .init("russian-twist", "Russian Twist", .obliques, [.abs], .bodyweight, .rotation, mode: .bodyweightReps,
              aliases: ["Russian Twists"], cues: ["Sit tall with your torso slightly leaned back.", "Turn your ribs from side to side."]),
        .init("cable-woodchopper", "Cable Woodchopper", .obliques, [.abs], .cable, .rotation,
              aliases: ["Cable Chop"], cues: ["Turn through your trunk as you pull the cable across.", "Control the return against tension."]),
        .init("cable-pallof-press", "Cable Pallof Press", .obliques, [.abs], .cable, .antiRotation,
              aliases: ["Pallof Press"], cues: ["Stand sideways to a chest-height pulley.", "Press forward without rotating toward the cable."]),
        .init("band-pallof-press", "Band Pallof Press", .obliques, [.abs], .resistanceBand, .antiRotation, mode: .bodyweightReps,
              cues: ["Anchor the band at chest height.", "Keep your hips square as you straighten your arms."]),
        .init("ab-wheel-rollout", "Ab Wheel Rollout", .abs, [.obliques, .lats], .abWheel, .rollout, mode: .bodyweightReps,
              aliases: ["Ab Roller"], cues: ["Start on your knees with ribs down.", "Roll out only as far as you can keep your lower back braced."]),

        // Cardio
        .init("treadmill", "Treadmill", .cardiovascular, [.quads, .calves], .treadmill, .cardio, mode: .cardio,
              aliases: ["Treadmill Run", "Treadmill Walk"], cues: ["Look forward and keep your hands relaxed.", "Adjust pace in gradual steps."]),
        .init("stationary-bike", "Stationary Bike", .cardiovascular, [.quads, .glutes], .bike, .cardio, mode: .cardio,
              aliases: ["Cycling", "Exercise Bike"], cues: ["Set the seat for a slight knee bend at the bottom.", "Pedal smoothly with relaxed shoulders."]),
        .init("rowing-ergometer", "Rowing Machine", .cardiovascular, [.quads, .upperBack], .rower, .cardio, mode: .cardio,
              aliases: ["Row Erg", "Erg Rowing"], cues: ["Drive with legs, then torso, then arms.", "Reverse the sequence on the recovery."]),
        .init("elliptical", "Elliptical", .cardiovascular, [.quads, .glutes], .elliptical, .cardio, mode: .cardio,
              cues: ["Keep your feet planted on the pedals.", "Hold an upright torso through the stride."]),
        .init("stair-climber", "Stair Climber", .cardiovascular, [.quads, .glutes], .stairClimber, .cardio, mode: .cardio,
              aliases: ["Stairmaster"], cues: ["Place your whole foot on each step.", "Keep your weight in your legs."]),
        .init("jump-rope", "Jump Rope", .cardiovascular, [.calves, .forearms], .jumpRope, .cardio, mode: .cardio,
              aliases: ["Skipping Rope"], cues: ["Make small, soft jumps.", "Turn the rope with your wrists."]),
    ]
}
