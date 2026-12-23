import Foundation

/// Websites no model sees, where Hover hands over to the user (SensitivePlace): only those that hold their passwords, bank accounts,
/// taxes or health records. Kept short on purpose, since Holo can neither see nor use a page listed here. The user adds or removes
/// sites in the menu.
public enum HiddenSites {
    /// Subdomains count. "bnpparibas" is a top-level domain of its own.
    static let sensitive: [String] = [
        // Passwords
        "1password.com", "1password.eu", "bitwarden.com", "bitwarden.eu", "lastpass.com", "dashlane.com", "pass.proton.me",
        "passwords.google.com", "keepersecurity.com", "keepersecurity.eu", "nordpass.com",
        // Banks
        "bnpparibas", "hellobank.fr", "credit-agricole.fr", "lcl.fr", "sg.fr", "caisse-epargne.fr", "banquepopulaire.fr",
        "creditmutuel.fr", "cic.fr", "labanquepostale.fr", "boursobank.com", "fortuneo.fr", "revolut.com", "n26.com",
        "hsbc.fr", "ing.fr", "ing.com", "ing.de", "ing.nl", "monabanq.com", "qonto.com", "wise.com", "paypal.com",
        "barclays.co.uk", "hsbc.co.uk", "lloydsbank.co.uk", "natwest.com", "santander.co.uk", "monzo.com",
        "chase.com", "bankofamerica.com", "wellsfargo.com", "citi.com", "capitalone.com", "americanexpress.com",
        "deutsche-bank.de", "commerzbank.de", "sparkasse.de", "bancosantander.es", "bbva.es", "caixabank.es",
        "intesasanpaolo.com", "unicredit.it", "rabobank.nl", "abnamro.nl", "coinbase.com", "binance.com",
        // Taxes
        "impots.gouv.fr", "tax.service.gov.uk", "irs.gov", "elster.de", "agenziaentrate.gov.it", "agenciatributaria.gob.es",
        // Health records
        "ameli.fr", "monespacesante.fr", "doctolib.fr", "mychart.com", "mychart.org",
    ]

    public static var list: [String] {
        get { Preferences.hiddenSites ?? sensitive }
        set { Preferences.hiddenSites = newValue }
    }

    public static func hides(_ address: String) -> Bool { hides(address, in: list) }

    static func hides(_ address: String, in sites: [String]) -> Bool {
        if passwordPage(address) { return true }
        guard let host = host(of: address) else { return false }
        return sites.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// A browser's own list of saved passwords: chrome://password-manager, edge://wallet/passwords, about:logins.
    static func passwordPage(_ address: String) -> Bool {
        address.range(of: #"^(about:logins|[a-z]+://(password-manager|(settings|wallet)/passwords))"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The host of a full address, or of one as an address bar shows it ("mabanque.bnpparibas/fr").
    /// Words being searched for have none.
    public static func host(of address: String) -> String? {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        guard let url = URL(string: text.contains("://") ? text : "https://" + text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
            let host = url.host?.lowercased(), host.contains(".")
        else { return nil }
        return host.hasSuffix(".") ? String(host.dropLast()) : host
    }
}
