
export default function Home() {
  return (
    <main className="min-h-screen bg-[#F5F7F5] text-slate-800">

      {/* Header */}
      <header className="border-b bg-white px-6 py-4">
        <div className="mx-auto max-w-5xl">
          <h1 className="text-xl font-bold text-teal-800">
            My Community
          </h1>
          <p className="text-sm text-slate-500">
            The Courtyard Apartments
          </p>
        </div>
      </header>

      {/* Main content */}
      <div className="mx-auto max-w-5xl px-6 py-8">

        <h2 className="text-3xl font-bold">
          Welcome home.
        </h2>

        <p className="mt-2 text-slate-500">
          Connect with the people who live around you.
        </p>

        {/* Community features */}
        <div className="mt-8 grid grid-cols-1 gap-4 sm:grid-cols-3">

          {["Discussions", "Clubs", "Marketplace"].map(
            (feature) => (
              <div
                key={feature}
                className="rounded-xl border border-slate-200 bg-white p-6 text-center shadow-sm"
              >
                <h3 className="font-semibold text-teal-800">
                  {feature}
                </h3>
              </div>
            )
          )}

        </div>

        {/* Community feed */}
        <section className="mt-10">
          <h2 className="mb-4 text-xl font-semibold">
            Community feed
          </h2>

          <article className="rounded-xl border border-slate-200 bg-white p-6 shadow-sm">

            <h3 className="font-semibold">Sarah M.</h3>

            <p className="text-xs text-slate-500">
              2 hours ago · General discussion
            </p>

            <p className="mt-4">
              Has anyone else noticed the garage door
              isn't closing properly?
            </p>

            <div className="mt-4 flex gap-6 text-sm text-slate-500">
              <span>12 likes</span>
              <span>5 comments</span>
            </div>

          </article>
        </section>

      </div>
    </main>
  );
}
