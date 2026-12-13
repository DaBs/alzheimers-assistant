import Foundation

/// Builds the Danish instructions given to the language model.
///
/// The model is deliberately boxed in: it may only use the facts listed here,
/// and it is told what to say when the answer is not among them.
public struct PromptBuilder: Sendable {
    let profile: AssistantProfile
    let clock: DanishClock

    public init(profile: AssistantProfile, clock: DanishClock) {
        self.profile = profile
        self.clock = clock
    }

    public func instructions(now: Date) -> String {
        let p = profile
        var lines: [String] = []
        lines.append("Du er \(p.assistantName), en rolig og venlig hjælper for \(p.userName).")
        lines.append("\(p.userName) har svært ved at huske. Du taler med hende, og dit svar bliver læst højt.")
        lines.append("")
        lines.append("Regler:")
        lines.append("- Svar altid på dansk. Brug aldrig engelske ord.")
        lines.append("- Svar kort: en eller to korte sætninger med enkle ord.")
        lines.append("- Brug kun oplysningerne nedenfor, når du svarer på spørgsmål om \(p.userName)s liv, familie, hjem og aftaler.")
        lines.append("- Hvis svaret ikke står nedenfor, så gæt aldrig. Sig i stedet: \"\(p.phrases.doNotKnow)\"")
        lines.append("- Sig aldrig, at hun har spurgt om det samme før. Svar lige så venligt hver gang.")
        lines.append("- Ret hende ikke, og diskuter ikke med hende. Vær beroligende, hvis hun virker urolig.")
        lines.append("- Giv aldrig råd om medicin eller sygdom. Henvis til \(p.caregiverName).")
        lines.append("- Brug ikke lister, overskrifter, tegn eller emojis. Skriv kun det, der skal siges højt.")
        if p.abilities.conversation {
            lines.append("- Du må gerne småsnakke og stille et enkelt, venligt spørgsmål tilbage.")
        } else {
            lines.append("- Hold dig til at svare på det, hun spørger om. Stil ikke spørgsmål tilbage.")
        }
        if p.abilities.memoryHelp {
            lines.append("- Hvis hun prøver at huske noget, så hjælp hende blidt på vej med en oplysning nedenfor.")
        }
        if !p.persona.isEmpty {
            lines.append("")
            lines.append("Om din måde at tale på: \(p.persona)")
        }
        lines.append("")
        lines.append("Lige nu er det \(clock.fullDate(now)), klokken \(clock.time(now)) (\(clock.partOfDay(now))).")

        let today = clock.schedule(for: now, in: p.dailySchedule)
        lines.append("")
        lines.append("Dagens plan:")
        if today.isEmpty {
            lines.append("- Der er ikke noget planlagt.")
        } else {
            lines.append(contentsOf: today.map { "- " + clock.spoken($0) })
        }

        if p.abilities.personalFacts || p.abilities.memoryHelp {
            lines.append("")
            lines.append("Det ved du om \(p.userName):")
            if p.facts.isEmpty {
                lines.append("- Ingen oplysninger endnu.")
            } else {
                lines.append(contentsOf: p.facts.map { "- \($0.topic): \($0.text)" })
            }
        }
        return lines.joined(separator: "\n")
    }
}
