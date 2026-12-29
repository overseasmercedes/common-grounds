
"use client";

import { useState } from "react";
import { createClient } from "../../lib/supabase/client";

export default function TestConnectionPage() {
  const [status, setStatus] = useState("Not tested");

  async function testConnection() {
    setStatus("Connecting...");

    try {
      const supabase = createClient();
      const { error } = await supabase.auth.getSession();

      if (error) {
        setStatus("Error: " + error.message);
        return;
      }

      const response = await fetch(
        `${process.env.NEXT_PUBLIC_SUPABASE_URL}/auth/v1/settings`,
        {
          headers: {
            apikey: process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
          },
        }
      );

      setStatus(
        response.ok
          ? "Successfully connected to Supabase!"
          : `Connection failed: HTTP ${response.status}`
      );
    } catch {
      setStatus("Unable to connect to Supabase.");
    }
  }

  return (
    <main className="min-h-screen bg-[#F5F7F5] p-8 text-slate-800">
      <h1 className="text-3xl font-bold">
        Database Connection Test
      </h1>

      <button
        onClick={testConnection}
        className="mt-6 rounded-lg bg-teal-800 px-5 py-3 text-white"
      >
        Test Connection
      </button>

      <p className="mt-4">{status}</p>
    </main>
  );
}
