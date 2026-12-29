
export default function MessagesPage() {
  const conversations = [
    {
      name: "Sarah M.",
      initials: "SM",
      message: "Yes, the bookshelf is still available!",
      time: "10 min",
    },
    {
      name: "James L.",
      initials: "JL",
      message: "Thanks for letting me know.",
      time: "2 hr",
    },
    {
      name: "Alex R.",
      initials: "AR",
      message: "Are you joining the running club?",
      time: "1 day",
    },
  ];

  return (
    <main className="min-h-screen bg-[#F5F7F5] text-slate-800">
      <div className="mx-auto max-w-5xl px-6 py-8">

        <h1 className="text-3xl font-bold">Messages</h1>

        <p className="mt-2 text-slate-500">
          Connect privately with your neighbors.
        </p>

        <div className="mt-8 grid min-h-[550px] overflow-hidden rounded-xl border border-slate-200 bg-white md:grid-cols-[280px_1fr]">

          {/* Conversation list */}
          <aside className="border-b border-slate-200 md:border-b-0 md:border-r">

            <div className="border-b border-slate-200 p-4">
              <input
                type="search"
                placeholder="Search messages"
                className="w-full rounded-lg border border-slate-200 px-3 py-2 text-sm"
              />
            </div>

            {conversations.map((conversation, index) => (
              <button
                key={conversation.name}
                className={`flex w-full items-center gap-3 border-b border-slate-100 p-4 text-left hover:bg-slate-50 ${
                  index === 0 ? "bg-teal-50" : ""
                }`}
              >
                <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-teal-100 text-sm font-semibold text-teal-800">
                  {conversation.initials}
                </div>

                <div className="min-w-0 flex-1">
                  <div className="flex justify-between gap-2">
                    <h3 className="text-sm font-semibold">
                      {conversation.name}
                    </h3>
                    <span className="text-xs text-slate-400">
                      {conversation.time}
                    </span>
                  </div>

                  <p className="truncate text-xs text-slate-500">
                    {conversation.message}
                  </p>
                </div>
              </button>
            ))}
          </aside>

          {/* Active conversation */}
          <section className="flex min-h-[400px] flex-col">

            <header className="border-b border-slate-200 p-4">
              <h2 className="font-semibold">Sarah M.</h2>
              <p className="text-xs text-slate-500">
                Community member
              </p>
            </header>

            <div className="flex flex-1 flex-col gap-4 p-5">

              <div className="max-w-[80%] self-end rounded-xl bg-teal-800 px-4 py-3 text-sm text-white">
                Hi! Is the bookshelf still available?
              </div>

              <div className="max-w-[80%] self-start rounded-xl bg-slate-100 px-4 py-3 text-sm">
                Yes, the bookshelf is still available!
              </div>

            </div>

            <div className="flex gap-2 border-t border-slate-200 p-4">
              <input
                type="text"
                placeholder="Write a message..."
                className="min-w-0 flex-1 rounded-lg border border-slate-200 px-4 py-3 text-sm"
              />

              <button className="rounded-lg bg-teal-800 px-5 py-3 text-sm font-medium text-white hover:bg-teal-700">
                Send
              </button>
            </div>

          </section>
        </div>
      </div>
    </main>
  );
}
