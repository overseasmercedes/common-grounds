
export default function ClubsPage() {
  return (
    <main className="min-h-screen bg-[#F5F7F5] text-slate-800">
      <div className="mx-auto max-w-5xl px-6 py-8">

        <div className="flex flex-wrap items-center justify-between gap-4">
          <div>
            <h1 className="text-3xl font-bold">Clubs</h1>
            <p className="mt-2 text-slate-500">
              Find neighbors who share your interests.
            </p>
          </div>

          <button className="rounded-lg bg-teal-800 px-5 py-3 text-sm font-medium text-white hover:bg-teal-700">
            + Create Club
          </button>
        </div>

        <section className="mt-10">
          <h2 className="mb-4 text-xl font-semibold">Discover clubs</h2>

          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
            {[
              {
                name: "Running Club",
                description: "Meet your neighbors for a run.",
                members: 12,
              },
              {
                name: "Book Club",
                description: "Read, discuss, and discover new books.",
                members: 8,
              },
              {
                name: "Pet Owners",
                description: "Connect with other pet-loving neighbors.",
                members: 24,
              },
            ].map((club) => (
              <article
                key={club.name}
                className="rounded-xl border border-slate-200 bg-white p-6 shadow-sm"
              >
                <h3 className="text-lg font-semibold text-teal-800">
                  {club.name}
                </h3>

                <p className="mt-2 text-sm text-slate-500">
                  {club.description}
                </p>

                <p className="mt-4 text-sm text-slate-500">
                  {club.members} members
                </p>

                <button className="mt-4 w-full rounded-lg border border-teal-800 py-2 text-sm font-medium text-teal-800 hover:bg-teal-50">
                  Join Club
                </button>
              </article>
            ))}
          </div>
        </section>

      </div>
    </main>
  );
}
