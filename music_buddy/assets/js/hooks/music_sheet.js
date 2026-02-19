// Music Sheet hook for rendering ABC notation using ABCjs
import abcjs from 'abcjs';

const MusicSheet = {
  mounted() {
    console.log("MusicSheet hook mounted");
    this.currentAbc = "";

    // Handle notation updates from LiveView
    this.handleEvent("update_notation", ({abc}) => {
      if (abc && abc !== this.currentAbc) {
        this.currentAbc = abc;
        this.renderNotation(abc);
      }
    });

    // Handle clear event
    this.handleEvent("clear_notation", () => {
      this.currentAbc = "";
      this.el.innerHTML = "";
    });
  },

  renderNotation(abc) {
    if (!abc || abc.trim() === "") {
      return;
    }

    try {
      abcjs.renderAbc(this.el, abc, {
        responsive: "resize",
        add_classes: true,
        staffwidth: 700,
        wrap: {
          minSpacing: 1.5,
          maxSpacing: 2.5,
          preferredMeasuresPerLine: 4
        },
        paddingleft: 10,
        paddingright: 10,
        paddingtop: 10,
        paddingbottom: 10
      });
    } catch (error) {
      console.error("ABCjs rendering error:", error);
    }
  },

  destroyed() {
    console.log("MusicSheet hook destroyed");
  }
};

export default MusicSheet;
