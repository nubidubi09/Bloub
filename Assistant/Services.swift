import Foundation

/// The services offered under Customize → Connectors → Discover (Ben approved the list, 27 Nov). Their public sign-in
/// details were read on 26 and 27 Nov; nearly none has been signed in to yet, and some may refuse Bloub. Logos are
/// from Simple Icons and belong to the services; one without a logo shows its first letter.
nonisolated struct Service: Identifiable, Sendable {
    let name: String, about: String, address: String
    let tint: UInt32
    let logo: String?
    /// Google only: its page with the setup steps, and what Bloub asks for with your own app ID.
    let guide: URL?
    let rights: [String]
    var id: String { name }
    var url: URL { URL(string: address)! }
    /// Google doesn't let an app sign itself up: you bring an app ID.
    var needsAppID: Bool { !rights.isEmpty }
    var movesMoney: Bool { Self.groups.contains { $0.money && $0.services.contains { $0.id == id } } }

    private init(_ name: String, _ about: String, _ address: String, _ tint: UInt32, logo: String? = nil, google: String? = nil, rights: [String] = []) {
        (self.name, self.about, self.address, self.tint, self.logo) = (name, about, "https://" + address, tint, logo)
        guide = google.flatMap { URL(string: "https://developers.google.com/workspace/\($0)/api/guides/configure-mcp-server") }
        self.rights = rights.map { "https://www.googleapis.com/auth/" + $0 }
    }

    static let all = groups.flatMap(\.services)
    /// Shown beside "Add your own". Picked by hand: Bloub counts nobody's use.
    static let mostUsed = ["Google Drive", "Gmail", "Google Calendar", "Notion", "Canva", "Linear"].compactMap { name in all.first { $0.name == name } }

    /// The groups with the services whose name, description or group matches. Everything for an empty search.
    static func found(_ query: String) -> [ServiceGroup] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return groups }
        return groups.compactMap { group in
            let whole = group.name.localizedStandardContains(query)
            let hits = group.services.filter { whole || $0.name.localizedStandardContains(query) || $0.about.localizedStandardContains(query) }
            return hits.isEmpty ? nil : ServiceGroup(name: group.name, money: group.money, services: hits)
        }
    }

    static let groups: [ServiceGroup] = [
        ServiceGroup(name: "Google · needs your own app ID once", services: [
            Service("Google Calendar", "Events and free time", "calendarmcp.googleapis.com/mcp/v1", 0x4285F4, logo: "googlecalendar", google: "calendar", rights: ["calendar.calendarlist.readonly", "calendar.events.freebusy", "calendar.events.readonly", "calendar.events"]),
            Service("Gmail", "Search and draft mail", "gmailmcp.googleapis.com/mcp/v1", 0xEA4335, logo: "gmail", google: "gmail", rights: ["gmail.readonly", "gmail.compose", "gmail.modify"]),
            Service("Google Drive", "Files", "drivemcp.googleapis.com/mcp/v1", 0x4285F4, logo: "googledrive", google: "drive", rights: ["drive.readonly", "drive.file"]),
            Service("Google Chat", "Messages", "chatmcp.googleapis.com/mcp/v1", 0x34A853, logo: "googlechat", google: "chat", rights: ["chat.spaces.readonly", "chat.memberships.readonly", "chat.messages.readonly", "chat.messages.create", "chat.users.readstate", "chat.users.spacesettings"]),
        ]),
        ServiceGroup(name: "Notes and files", services: [
            Service("Notion", "Pages and databases", "mcp.notion.com/mcp", 0x000000, logo: "notion"),
            Service("Coda", "Docs and tables", "coda.io/apis/mcp", 0xF46A54, logo: "coda"),
            Service("Slite", "Team notes", "api.slite.com/mcp", 0x4B4BE8),
            Service("Guru", "Company knowledge", "mcp.api.getguru.com/mcp", 0x1F9C6B),
            Service("Dropbox", "Files", "mcp.dropbox.com/mcp", 0x0061FF, logo: "dropbox"),
        ]),
        ServiceGroup(name: "Tasks and projects", services: [
            Service("Linear", "Issues and projects", "mcp.linear.app/mcp", 0x5E6AD2, logo: "linear"),
            Service("Todoist", "Tasks", "ai.todoist.net/mcp", 0xE44332, logo: "todoist"),
            Service("Atlassian", "Jira and Confluence", "mcp.atlassian.com/v1/mcp/authv2", 0x0052CC, logo: "atlassian"),
            Service("monday.com", "Boards", "mcp.monday.com/mcp", 0xE8365D),
            Service("ClickUp", "Tasks and docs", "mcp.clickup.com/mcp", 0x7B68EE, logo: "clickup"),
            Service("Shortcut", "Stories", "mcp.shortcut.com/mcp", 0x494BCB, logo: "shortcut"),
            Service("Airtable", "Tables", "mcp.airtable.com/mcp", 0x18BFFF, logo: "airtable"),
        ]),
        ServiceGroup(name: "Meetings, mail and reading", services: [
            Service("Calendly", "Booking links", "mcp.calendly.com", 0x006BFF, logo: "calendly"),
            Service("Cal.com", "Bookings", "mcp.cal.com/mcp", 0x292929, logo: "calcom"),
            Service("Granola", "Meeting notes", "mcp.granola.ai/mcp", 0x6E8B3D),
            Service("Fireflies", "Meeting notes", "api.fireflies.ai/mcp", 0x6B3FD4),
            Service("Fathom", "Meeting notes", "api.fathom.ai/mcp", 0x6E62E5),
            Service("Otter", "Meeting notes", "mcp.otter.ai/mcp", 0x1A73E8),
            Service("tl;dv", "Meeting recordings", "mcp.tldv.io/mcp", 0x4A4AE0),
            Service("Superhuman", "Mail", "mcp.mail.superhuman.com/mcp", 0x7A5AF8),
            Service("Readwise", "Saved highlights", "mcp2.readwise.io/mcp", 0x222222),
        ]),
        ServiceGroup(name: "Design and websites", services: [
            Service("Figma", "Designs", "mcp.figma.com/mcp", 0xF24E1E, logo: "figma"),
            Service("Canva", "Designs", "mcp.canva.com/mcp", 0x00A8B0),
            Service("Miro", "Whiteboards", "mcp.miro.com/", 0x050038, logo: "miro"),
            Service("Framer", "Websites", "mcp.framer.com/mcp", 0x0055FF, logo: "framer"),
            Service("Webflow", "Websites", "mcp.webflow.com/mcp", 0x146EF5, logo: "webflow"),
            Service("Wix", "Websites", "mcp.wix.com/mcp", 0x0C6EFC, logo: "wix"),
            Service("Gamma", "Slides", "mcp.gamma.app/mcp", 0x8B3DFF),
            Service("Excalidraw", "Sketches", "mcp.excalidraw.com/mcp", 0x6965DB, logo: "excalidraw"),
            Service("Lovable", "App builder", "mcp.lovable.dev", 0xE8467C),
        ]),
        ServiceGroup(name: "Developers", services: [
            Service("Sentry", "App errors", "mcp.sentry.dev/mcp", 0x362D59, logo: "sentry"),
            Service("GitLab", "Code and issues", "gitlab.com/api/v4/mcp", 0xFC6D26, logo: "gitlab"),
            Service("Vercel", "Deploys", "mcp.vercel.com", 0x000000, logo: "vercel"),
            Service("Netlify", "Websites", "netlify-mcp.netlify.app/mcp", 0x000000, logo: "netlify"),
            Service("Cloudflare", "Your account", "mcp.cloudflare.com/mcp", 0xF38020, logo: "cloudflare"),
            Service("Cloudflare logs", "Logs and traffic", "observability.mcp.cloudflare.com/mcp", 0xF38020, logo: "cloudflare"),
            Service("Supabase", "Database", "mcp.supabase.com/mcp", 0x3FCF8E, logo: "supabase"),
            Service("Neon", "Database", "mcp.neon.tech/mcp", 0x34D59A, logo: "neon"),
            Service("Prisma", "Database", "mcp.prisma.io/mcp", 0x2D3748, logo: "prisma"),
            Service("Railway", "Hosting", "mcp.railway.com", 0x0B0D0E, logo: "railway"),
            Service("Buildkite", "Builds", "mcp.buildkite.com/mcp", 0x14CC80, logo: "buildkite"),
            Service("Postman", "API tests", "mcp.postman.com/mcp", 0xFF6C37, logo: "postman"),
            Service("Grafana", "Dashboards", "mcp.grafana.com/mcp", 0xF46800, logo: "grafana"),
            Service("Datadog", "Monitoring", "mcp.datadoghq.com/api/unstable/mcp-server/mcp", 0x632CA6, logo: "datadog"),
            Service("Honeycomb", "Monitoring", "mcp.honeycomb.io/mcp", 0xE0A100),
            Service("New Relic", "Monitoring", "mcp.newrelic.com/mcp/", 0x1CE783, logo: "newrelic"),
            Service("Apify", "Web data", "mcp.apify.com", 0x2E9E3F),
            Service("Globalping", "Network checks", "mcp.globalping.dev/mcp", 0x17A398),
            Service("Jam", "Bug reports", "mcp.jam.dev/mcp", 0xB03DE0),
        ]),
        ServiceGroup(name: "Data and search ranking", services: [
            Service("PostHog", "Product numbers", "mcp.posthog.com/mcp", 0x000000, logo: "posthog"),
            Service("Amplitude", "Product numbers", "mcp.amplitude.com/mcp", 0x1E61F0),
            Service("Mixpanel", "Product numbers", "mcp.mixpanel.com/mcp", 0x7856FF, logo: "mixpanel"),
            Service("Hex", "Data notebooks", "app.hex.tech/mcp", 0x4A2D6B),
            Service("Semrush", "Search ranking", "mcp.semrush.com/v1/mcp", 0xFF642D, logo: "semrush"),
            Service("Ahrefs", "Search ranking", "api.ahrefs.com/mcp/mcp", 0xFF7A1A),
        ]),
        ServiceGroup(name: "Customers, forms and newsletters", services: [
            Service("Intercom", "Support chats", "mcp.intercom.com/mcp", 0x6AFDEF, logo: "intercom"),
            Service("Attio", "Customers", "mcp.attio.com/mcp", 0x222222),
            Service("Close", "Sales", "mcp.close.com/mcp", 0x1E6FE8),
            Service("Salesforce", "Sales", "api.salesforce.com/platform/mcp/v1/sobject-all", 0x00A1E0),
            Service("Mailchimp", "Newsletters", "mcp.mailchimp.com/mcp", 0xFFE01B, logo: "mailchimp"),
            Service("Klaviyo", "Marketing mail", "mcp.klaviyo.com/mcp", 0x222222),
            Service("Kit", "Newsletters", "app.kit.com/mcp", 0x000000, logo: "kit"),
            Service("Resend", "Send mail", "mcp.resend.com/mcp", 0x000000, logo: "resend"),
            Service("Typeform", "Forms", "api.typeform.com/mcp", 0x262627, logo: "typeform"),
            Service("SurveyMonkey", "Surveys", "mcp.surveymonkey.com/mcp", 0x00BF6F, logo: "surveymonkey"),
            Service("Tally", "Forms", "api.tally.so/mcp", 0x222222),
        ]),
        ServiceGroup(name: "Money · be careful with “Allow”", money: true, services: [
            Service("Stripe", "Payments", "mcp.stripe.com", 0x635BFF, logo: "stripe"),
            Service("PayPal", "Payments", "mcp.paypal.com/mcp", 0x002991, logo: "paypal"),
            Service("Square", "Payments", "mcp.squareup.com/mcp", 0x3E4348, logo: "square"),
            Service("Mercury", "Bank account", "mcp.mercury.com/mcp", 0x5266EB),
            Service("Ramp", "Company cards", "mcp.ramp.com/mcp", 0x8A9A00),
        ]),
        ServiceGroup(name: "Content and automation", services: [
            Service("Contentful", "Website content", "mcp.contentful.com/mcp", 0x2478CC, logo: "contentful"),
            Service("Sanity", "Website content", "mcp.sanity.io", 0x0D0E12, logo: "sanity"),
            Service("Zapier", "Links other apps", "mcp.zapier.com/api/v1/connect", 0xFF4F00, logo: "zapier"),
        ]),
        ServiceGroup(name: "Documentation and search · no sign-in", services: [
            Service("Hugging Face", "Models", "huggingface.co/mcp", 0xFFD21E, logo: "huggingface"),
            Service("Cloudflare docs", "Documentation", "docs.mcp.cloudflare.com/mcp", 0xF38020, logo: "cloudflare"),
            Service("Context7", "Library docs", "mcp.context7.com/mcp", 0x10A37F),
            Service("DeepWiki", "Docs for code", "mcp.deepwiki.com/mcp", 0x2563EB),
            Service("Exa", "Web search", "mcp.exa.ai/mcp", 0x1F40ED),
            Service("Firecrawl", "Reads web pages", "mcp.firecrawl.dev/v2/mcp", 0xFA5D19),
            Service("Microsoft Learn", "Documentation", "learn.microsoft.com/api/mcp", 0x0078D4),
            Service("AWS docs", "Documentation", "knowledge-mcp.global.api.aws", 0xD97706),
            Service("Astro docs", "Documentation", "mcp.docs.astro.build/mcp", 0xBC52EE, logo: "astro"),
            Service("GoDaddy", "Domain names", "api.godaddy.com/v1/domains/mcp", 0x00838A, logo: "godaddy"),
        ]),
    ]
}

nonisolated struct ServiceGroup: Identifiable, Sendable {
    let name: String
    var money = false // these can move money: "Allow all" says so
    let services: [Service]
    var id: String { name }
}
