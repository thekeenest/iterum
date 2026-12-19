import { MeshGradient } from "@paper-design/shaders-react";
import { useCalm } from "../calm";


/** The hero's ground: slow wine and iron, grain-heavy so it reads as cloth rather than light. */
export default function ShaderField() {
  const calm = useCalm();
  return (
    <div className={calm ? "absolute inset-0" : "absolute inset-0 opacity-0 animate-[fadein_1.6s_cubic-bezier(0.16,1,0.3,1)_0.1s_forwards]"}>
      <MeshGradient
        className="absolute inset-0"
        style={{ width: "100%", height: "100%" }}
        colors={["#0f0e0d", "#5c1526", "#161514", "#8e2236", "#1f0c11", "#2b1a17"]}
        distortion={0.85}
        swirl={0.35}
        grainMixer={0.28}
        grainOverlay={0.34}
        speed={calm ? 0 : 0.12}
        maxPixelCount={1920 * 1080}
      />
      <div className="absolute inset-0 bg-[linear-gradient(180deg,rgb(15_14_13/0.35)_0%,rgb(15_14_13/0.15)_40%,rgb(22_21_20/0.7)_100%)]" />
    </div>
  );
}
