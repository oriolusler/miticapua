package com.oriolsoler.pua.controller;

import com.oriolsoler.pua.entities.Image;
import com.oriolsoler.pua.entities.Pua;
import com.oriolsoler.pua.repository.ImageRepository;
import com.oriolsoler.pua.repository.PuaRepository;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpSession;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.*;
import org.springframework.core.io.ByteArrayResource;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;
import java.util.stream.Collectors;
import org.springframework.stereotype.Controller;
import org.springframework.ui.Model;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.multipart.MultipartFile;

import java.io.IOException;
import java.time.LocalDate;
import java.util.List;
import java.util.UUID;

import static com.oriolsoler.pua.entities.Pua.PUEROS;

@Controller
public class PuaController {

    @Value("${BACKWEB_PASSWORD:}")
    private String password;

    private final PuaRepository puaRepository;
    private final ImageRepository imageRepository;

    public PuaController(PuaRepository puaRepository, ImageRepository imageRepository) {
        this.puaRepository = puaRepository;
        this.imageRepository = imageRepository;
    }

    @GetMapping("/")
    public String addProductUI(Model model) {
        model.addAttribute("pua", new Pua());
        model.addAttribute("pueros", PUEROS);
        return "add-pua";
    }

    @PostMapping("/add")
    @Transactional(rollbackFor = IOException.class)
    public String addProduct(@ModelAttribute Pua pua,
                             @RequestParam("imageFile") List<MultipartFile> files) throws IOException {
        pua.setId(UUID.randomUUID());
        var saved = puaRepository.save(pua);
        long total = 0;
        for (var file : files) {
            if (file.isEmpty()) continue;
            total += file.getSize();
            if (total > 50_000_000) {
                throw new ResponseStatusException(HttpStatus.PAYLOAD_TOO_LARGE);
            }
            String type = file.getContentType();
            if (type == null || !type.matches("(image|video|audio)/[a-zA-Z0-9.+-]+") || type.equalsIgnoreCase("image/svg+xml")) {
                throw new ResponseStatusException(HttpStatus.UNSUPPORTED_MEDIA_TYPE);
            }
            imageRepository.save(new Image(file.getBytes(), saved, type));
        }
        return "redirect:/resume";
    }

    @GetMapping("/resume")
    public String listProducts(Model model) {
        int year = LocalDate.now().getYear();
        var count = puaRepository.findAll()
                .stream()
                .filter(it -> it.getOccurredAt().getYear() == year)
                .count();

        model.addAttribute("puesCount", count);
        model.addAttribute("year", year);
        return "resume";
    }

    @PostMapping("/backweb")
    public String login(@RequestParam String password, HttpServletRequest request) {
        if (this.password.isBlank() || !this.password.equals(password)) {
            return "redirect:/backweb?error";
        }
        var session = request.getSession();
        request.changeSessionId();
        session.setAttribute("backweb", true);
        return "redirect:/backweb";
    }

    @PostMapping("/backweb/logout")
    public String logout(HttpSession session) {
        session.invalidate();
        return "redirect:/backweb";
    }

    @GetMapping("/backweb")
    public String backweb(@RequestParam(required = false) Integer year, HttpSession session,
                          jakarta.servlet.http.HttpServletResponse response, Model model) {
        response.setHeader("Cache-Control", "no-store");
        if (!Boolean.TRUE.equals(session.getAttribute("backweb"))) {
            return "login";
        }
        int selected = year == null ? LocalDate.now().getYear() : year;
        var pues = puaRepository.findAll().stream()
                .filter(pua -> pua.getOccurredAt() != null && pua.getOccurredAt().getYear() == selected)
                .sorted(java.util.Comparator.comparing(Pua::getOccurredAt).reversed())
                .toList();
        model.addAttribute("year", selected);
        model.addAttribute("pues", pues);
        model.addAttribute("media", imageRepository.findAttachments(selected).stream()
                .collect(Collectors.groupingBy(ImageRepository.Attachment::getPuaId)));
        return "backweb";
    }

    @GetMapping("/get-image/{id}")
    public ResponseEntity<ByteArrayResource> getImage(@PathVariable UUID id, HttpSession session) {
        if (!Boolean.TRUE.equals(session.getAttribute("backweb"))) {
            return ResponseEntity.status(HttpStatus.FORBIDDEN).build();
        }
        return imageRepository.findById(id).map(image -> ResponseEntity.ok()
                .cacheControl(CacheControl.noStore())
                .header("Content-Security-Policy", "default-src 'none'; sandbox")
                .header("X-Content-Type-Options", "nosniff")
                .contentType(MediaType.parseMediaType(image.getType()))
                .body(new ByteArrayResource(image.getContent())))
                .orElseGet(() -> ResponseEntity.notFound().build());
    }
}
