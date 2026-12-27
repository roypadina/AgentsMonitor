var here = AppContext.BaseDirectory;
File.AppendAllText(Path.Combine(here, "agy.runs"), "run\n");
using var output = Console.OpenStandardOutput();
output.Write(File.ReadAllBytes(Path.Combine(here, "agy.out")));
